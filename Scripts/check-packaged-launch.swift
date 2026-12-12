#!/usr/bin/env swift
import AppKit
import Foundation

// Open the signed bundle through Launch Services, with a disposable home.
// Only terminate the instance returned by this particular launch request.
func require(_ condition: Bool, _ message: String) {
    if !condition { fputs("FAIL: " + message + "\n", stderr); exit(1) }
}

let fm = FileManager.default
let publicReview = CommandLine.arguments.dropFirst().contains("--public")
let packageName = "dist/Plaude.app"
let bundleURL = URL(fileURLWithPath: packageName, isDirectory: true).resolvingSymlinksInPath()
guard let bundle = Bundle(url: bundleURL), let identifier = bundle.bundleIdentifier else {
    fputs("Build \(packageName) first.\n", stderr); exit(1)
}
require((bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String) == "Plaude", "Incorrect app permission display name")
require(identifier == (publicReview ? "app.plaude.community" : "local.plaude.native"), "Incorrect packaged app identity")
if publicReview {
    require(identifier == "app.plaude.community", "Public preview must not use the owner's app identifier")
    guard let resources = bundle.resourceURL else { exit(1) }
    require(fm.fileExists(atPath: resources.appendingPathComponent("PublicEdition.json").path), "Public marker missing")
    let enumerator = fm.enumerator(at: resources, includingPropertiesForKeys: nil)
    let privateNames = Set(["models.json", "auth.json", "call-model.json", "keychain-password"])
    for url in (enumerator?.allObjects as? [URL]) ?? [] {
        require(!privateNames.contains(url.lastPathComponent), "Unexpected user configuration in package")
    }
}
for key in ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSScreenCaptureUsageDescription"] {
    require((bundle.infoDictionary?[key] as? String)?.isEmpty == false, "Missing " + key)
}
require(NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty,
        "Plaude is already running. Keep that instance and its drafts intact.")
let env = ProcessInfo.processInfo.environment
let bundledPi = publicReview ? bundle.resourceURL?.appendingPathComponent("PiCLI/bin/pi").path : nil
let hasBundledPi = bundledPi.map { fm.isExecutableFile(atPath: $0) } ?? false
if publicReview && CommandLine.arguments.dropFirst().contains("--require-bundled-pi") {
    require(hasBundledPi, "Expected a self-contained public Pi executable")
}
let paths = [bundledPi, env["PLAUDE_PI_EXECUTABLE"], fm.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Plaude/Runtime/bin/pi").path].compactMap { $0 }
    + (env["PATH"] ?? "").split(separator: ":").map { String($0) + "/pi" }
guard let pi = paths.first(where: { $0.hasPrefix("/") && fm.isExecutableFile(atPath: $0) }) else {
    fputs("Set PLAUDE_PI_EXECUTABLE to the installed Pi CLI.\n", stderr); exit(1)
}
let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("plaude-probe-" + UUID().uuidString)
try fm.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
let privateSupport = home.appendingPathComponent("Library/Application Support/Plaude", isDirectory:true)
let privateAgent = privateSupport.appendingPathComponent("Runtime/pi-home/agent", isDirectory:true)
let sentinel = "fixture-private-model-never-import"
if publicReview {
    try fm.createDirectory(at: privateAgent, withIntermediateDirectories:true)
    if !hasBundledPi {
        let publicBin = home.appendingPathComponent("Library/Application Support/Plaude Community/Runtime/bin")
        try fm.createDirectory(at:publicBin,withIntermediateDirectories:true)
        try fm.createSymbolicLink(at:publicBin.appendingPathComponent("pi"),withDestinationURL:URL(fileURLWithPath:pi))
    }
    try Data("{\"providers\":{\"fixture\":{\"models\":[{\"id\":\"\(sentinel)\"}]}}}".utf8)
        .write(to:privateAgent.appendingPathComponent("models.json"))
    try Data("{\"defaultProvider\":\"fixture\",\"defaultModel\":\"\(sentinel)\"}".utf8)
        .write(to:privateAgent.appendingPathComponent("settings.json"))
}
let config = NSWorkspace.OpenConfiguration()
config.createsNewApplicationInstance = true
config.activates = false
config.addsToRecentItems = false
config.arguments = ["-desktopClawdEnabled", "NO", "-companionWakeEnabled", "NO",
                    "-ApplePersistenceIgnoreState", "YES", "-NSQuitAlwaysKeepsWindows", "NO"]
config.environment = ["HOME":home.path, "CFFIXED_USER_HOME":home.path, "PATH":"/usr/bin:/bin:/usr/sbin:/sbin",
                      "PLAUDE_CLAWD_SILENT_TESTS":"1"]
if !hasBundledPi { config.environment["PLAUDE_PI_EXECUTABLE"] = pi }
let instance: NSRunningApplication? = await withCheckedContinuation { continuation in
    NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { app, _ in continuation.resume(returning: app) }
}
guard let app = instance, app.bundleURL?.resolvingSymlinksInPath().path == bundleURL.path else {
    fputs("Failed to launch the packaged application.\n", stderr); exit(1)
}
require(app.bundleIdentifier == identifier, "Launch Services attributed the wrong app identity")
require(app.localizedName == "Plaude", "Launch Services still shows the old app name")
let pid = app.processIdentifier
func phases() throws -> [String] {
    let log = Process(), pipe = Pipe()
    log.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    log.arguments = ["show", "--last", "1m", "--style", "compact", "--predicate",
                     "processID == \(pid) AND subsystem == \"local.plaude\" AND category == \"startup\""]
    log.standardOutput = pipe
    try log.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    log.waitUntilExit()
    return String(decoding:output, as:UTF8.self).split(separator:"\n").compactMap { line in
        guard let marker = line.range(of:"phase=") else { return nil }
        return String(line[marker.upperBound...])
    }
}
var records: [String] = []
let deadline = Date().addingTimeInterval(25)
while !app.isTerminated && Date() < deadline {
    try await Task.sleep(for:.seconds(2))
    records = (try? phases()) ?? []
    if records.contains(where: { $0.hasPrefix("launchSettled ") || $0.hasPrefix("backendFailed ") }) { break }
}
records.forEach { print($0) }
require(!app.isTerminated, "Unexpected process exit")
require(app.terminate(), "Graceful termination was declined")
for _ in 0..<60 where !app.isTerminated { try await Task.sleep(for:.milliseconds(100)) }
require(app.isTerminated, "App still running. Retaining its temporary home.")
let support = home.appendingPathComponent(publicReview ? "Library/Application Support/Plaude Community" : "Library/Application Support/Plaude")
let isolated = fm.fileExists(atPath: support.appendingPathComponent("Runtime/sessions").path)
if publicReview {
    let agent = support.appendingPathComponent("Runtime/pi-home/agent")
    for name in ["models.json", "auth.json", "settings.json"] {
        if let bytes = try? Data(contentsOf:agent.appendingPathComponent(name)) {
            require(!String(decoding:bytes,as:UTF8.self).contains(sentinel), "Public preview imported the synthetic private model")
            let object = (try? JSONSerialization.jsonObject(with: bytes)) as? [String:Any] ?? [:]
            if name == "models.json" {
                require((object["providers"] as? [String:Any])?.isEmpty != false, "Initial setup includes a configured provider")
            } else if name == "auth.json" {
                require(object.isEmpty, "Initial setup includes credentials")
            } else {
                require(((object["defaultModel"] as? String) ?? "").isEmpty, "Initial setup preselects a model")
            }
        }
    }
    require(!fm.fileExists(atPath: privateSupport.appendingPathComponent("Runtime/sessions").path), "Public preview touched the private runtime")
}
try fm.removeItem(at: home)
require(isolated, "Temporary runtime missing")
for phase in ["launchPresented", "backendReady", "historyLoaded", "workspaceAvailable", "launchSettled"] {
    require(records.contains(where: { $0.hasPrefix(phase + " ") }), "Missing startup milestone: " + phase)
}
print("PASS: packaged launch, isolated Pi home, workspace handoff and graceful exit")
