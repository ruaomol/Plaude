import AppKit
import PiKit
@testable import PiriAssistant
@testable import Plaude

@main struct CuetBackgroundDuetChecks {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              home.contains("/plaude-probe-"), !FileManager.default.fileExists(atPath: PiRuntime.sessions.path) else {
            throw RPCError("Disposable home required")
        }
        try PiRuntime.prepareDirectories()
        let realPi = PiRuntime.executable
        let setup = URL(fileURLWithPath: home, isDirectory: true)
        let project = setup.appendingPathComponent("fixture.ts")
        let wrapper = setup.appendingPathComponent("fixture-pi")
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let base = try String(contentsOf: root.appendingPathComponent("Tests/RuntimeBridge/fixtures/pi-offline-provider.ts"), encoding: .utf8)
        let withWrite = base
            .replacingOccurrences(of: "const content=tool?", with: #"""
                const user = context.messages.at(-1)?.role === "user";
                const writeAmendment = user && input.includes("fixture-live-addition")
                const writeContinuation = user && input.includes("fixture-explicit-continuation")
                const writeCold = user && input.includes("fixture-cold-continuation")
                const liveSetup = user && input.includes("fixture-active-steer")
                const writePage = user && input.includes("fixture-create-page")
                if (liveSetup) writeFileSync(directory+"/cuet-steer-ready","ready")
                const content=writeAmendment?[{type:"toolCall",id:"steer-note",name:"write",arguments:{path:"steered.txt",content:"Follow-up applied in same run"}}]:
                    writeContinuation?[{type:"toolCall",id:"continue-note",name:"write",arguments:{path:"credits.txt",content:"Continued original job"}}]:
                    writeCold?[{type:"toolCall",id:"cold-note",name:"write",arguments:{path:"cold.txt",content:"Reloaded exact original session"}}]:
                    liveSetup?[{type:"toolCall",id:"preflight",name:"ls",arguments:{path:"."}}]:
                    writePage?[{type:"toolCall",id:"author-page",name:"write",arguments:{path:"index.html",content:"<!doctype html><title>Cuet fixture</title><h1>Written in Duet</h1>"}}]:tool?
                """#)
            .replacingOccurrences(of: #"stopReason:tool?"#, with: #"stopReason:content[0].type==="toolCall"?"#)
            .replacingOccurrences(of: "if(motion && !motion[1])", with: "if(writePage) await new Promise(resolve=>setTimeout(resolve,700));\n       if(liveSetup) { const deadline=Date.now()+9000; while(!existsSync(directory+'/cuet-steer-release')&&Date.now()<deadline) await new Promise(resolve=>setTimeout(resolve,20)); }\n       if(motion && !motion[1])")
        try withWrite.write(to: project, atomically: true, encoding: .utf8)
        func quote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        try ("#!/bin/sh\nexec " + quote(realPi) + " \"$@\" -e " + quote(project.path) + "\n")
            .write(to: wrapper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: wrapper.path)
        try FileManager.default.createDirectory(at: PiRuntime.agentDirectory, withIntermediateDirectories: true)
        try #"{"defaultProvider":"fixture","defaultModel":"test"}"#.write(
            to: PiRuntime.home.appendingPathComponent("agent/settings.json"), atomically: true, encoding: .utf8)
        let domain = PlaudeEdition.publicBundleIdentifier
        if PlaudeEdition.isPublic {
            guard domain.hasPrefix("app.plaude.test.") else { throw RPCError("Isolated public suite required") }
            try #"{"providers":{"fixture":{"api":"openai-completions","baseUrl":"http://127.0.0.1:1","apiKey":"fixture","models":[{"id":"test"}]}}}"#.write(
                to: PiRuntime.agentDirectory.appendingPathComponent("models.json"), atomically: true, encoding: .utf8)
        }
        defer {
            if PlaudeEdition.isPublic { UserDefaults.standard.removePersistentDomain(forName: domain) }
        }
        let suite = "plaude-probe-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "independentRuntimeV1")
        let store = AppStore(starting: false, defaults: defaults,
                             sessionIndexURL: PiRuntime.root.appendingPathComponent("probe.json"))
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite) }
        let assistant = PlaudeAssistant(profile: store.profile, window: nil, openMain: {})
        var opens = 0
        store.bindCuet(assistant) { opens += 1 }
        guard let launch = assistant.duetAction else { throw RPCError("Cuet admission not installed") }
        let scope = CuetOrigin(channel: "main", profile: store.profile)
        store.draft = "Do not consume this foreground draft."
        let initialMode = store.mode, initialSession = store.sessionID
        let denied = await launch(.task("Never deliver"), .init(channel: "main", profile: store.profile + "-stale"))
        guard !denied else { throw RPCError("Stale profile admitted") }
        let queuedID = UUID()
        let acceptedOffline = await launch(.task("fixture-later", id: queuedID), scope)
        guard acceptedOffline else { throw RPCError("Durable acceptance blocked while Pi reconnects: \(store.potsError ?? "")") }
        try await wait { store.potsJobs.contains(where: { $0.id == queuedID.uuidString && $0.run == 1 }) }
        // Simulate a task row whose button captured the initial schedule before
        // the queue formed its first native execution offer.
        guard let queued = PotsJob(.object([
            "id": .string(queuedID.uuidString), "kind": .string("dot"), "target": .string("main"),
            "title": .string("fixture-later"), "status": .string("scheduled"), "at": .number(1),
            "run": .number(0), "fromCuet": .bool(true)
        ])) else { throw RPCError("Missing queued Duet job") }
        let cancelled = await store.managePots(queued, cancel: true)
        guard cancelled else { throw RPCError("Queued cancellation failed: \(store.potsError ?? "")") }
        try await wait { !store.potsJobs.contains(where: { $0.id == queuedID.uuidString }) }
        try await store.client.start(executable: wrapper.path)
        store.isConnected = true
        if PlaudeEdition.isPublic {
            await store.prepareModelPicker()
            guard let model = store.models.first(where: { $0.id == "fixture:test" }) else { throw RPCError("Fixture unavailable") }
            await store.selectModel(model)
            guard store.publicChatModelReady else { throw RPCError("Background model not confirmed") }
        }
        let site = UUID()
        let accepted = await launch(.task("fixture-create-page", id: site), scope)
        guard accepted, opens == 0, store.mode == initialMode, store.sessionID == initialSession,
              store.draft == "Do not consume this foreground draft." else { throw RPCError("Admission changed the foreground") }
        try await wait { store.potsJobs.first { $0.id == site.uuidString }?.status == "running" }
        // The same ACPClient can continue serving a separate foreground session
        // while Pots waits for the job's own Pi process.
        let other = try await store.client.request("session/new", params: ["cwd": .string(PiRuntime.workspace.path)])
        let payload: JSON = .array([.object(["type": .string("text"), "text": .string("Unrelated foreground question")])])
        let response = try await store.client.request("session/prompt", params: ["sessionId": other["sessionId"], "prompt": payload])
        guard response["stopReason"].string == "end_turn" else { throw RPCError("Foreground request could not complete") }
        try await wait { store.potsJobs.first { $0.id == site.uuidString }.map { ["done", "failed", "review"].contains($0.status) } == true }
        guard let job = store.potsJobs.first(where: { $0.id == site.uuidString }), job.status == "done",
              job.finishedAt != nil, job.artifacts.map(\.relativePath).contains("index.html"), job.unread, job.fromCuet,
              job.session != other["sessionId"].string, opens == 0, store.mode == initialMode,
              store.sessionID == initialSession, store.draft == "Do not consume this foreground draft." else {
            throw RPCError("Wrong result, owner, or foreground state: \(String(describing: store.potsJobs.first { $0.id == site.uuidString }))")
        }
        let folder = PotsRuntime.directory(for: store.profile).appendingPathComponent("CuetProjects/\(site.uuidString)")
        let written = try String(contentsOf: folder.appendingPathComponent("index.html"), encoding: .utf8)
        guard written.contains("Written in Duet") else { throw RPCError("Missing local authoring result") }
        let before = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("index.html").path)[.modificationDate] as? Date
        let wrong = await store.amendCuetJob(id: site.uuidString, channel: "main", owner: store.profile + "-other",
                                             request: "fixture-explicit-continuation", resume: true)
        guard !wrong else { throw RPCError("An unrelated profile could continue a Duet job") }
        let queuedContinuation = await store.amendCuetJob(id: site.uuidString, channel: "main", owner: store.profile,
                                                          request: "fixture-explicit-continuation", resume: true)
        guard queuedContinuation else { throw RPCError("Original Duet job continuation was not accepted") }
        try await wait { store.potsJobs.contains { $0.id == site.uuidString && $0.run == 2 && ["done","failed","review"].contains($0.status) } }
        let after = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("index.html").path)[.modificationDate] as? Date
        let continued = store.potsJobs.first { $0.id == site.uuidString }
        guard continued?.session == job.session, continued?.status == "done", before == after,
              continued?.artifacts.map(\.relativePath).contains("credits.txt") == true else {
            throw RPCError("Continuation changed the session, rewrote the original file, or missed its new output: \(String(describing: continued))")
        }
        // Force the isolated Pi subprocesses away. The next explicit
        // continuation must load the existing persisted session, not create one.
        store.client.stop()
        try await store.client.start(executable: wrapper.path)
        store.isConnected = true
        let resumedAfterReconnect = await store.amendCuetJob(id: site.uuidString, channel: "main", owner: store.profile,
                                                             request: "fixture-cold-continuation", resume: true)
        guard resumedAfterReconnect else { throw RPCError("Cold continuation was not queued") }
        try await wait { store.potsJobs.contains { $0.id == site.uuidString && $0.run == 3 && ["done","failed","review"].contains($0.status) } }
        guard let reloaded = store.potsJobs.first(where: { $0.id == site.uuidString }), reloaded.session == job.session,
              reloaded.status == "done", reloaded.artifacts.map(\.relativePath).contains("cold.txt") else {
            throw RPCError("Cold continuation did not reload the exact original session: \(String(describing: store.potsJobs.first { $0.id == site.uuidString }))")
        }
        let steering = UUID()
        let started = await launch(.task("fixture-active-steer", id: steering), scope)
        guard started else { throw RPCError("Could not admit the steer fixture") }
        let ready = PiRuntime.agentDirectory.appendingPathComponent("cuet-steer-ready")
        try await wait { FileManager.default.fileExists(atPath: ready.path) }
        let sent = await store.amendCuetJob(id: steering.uuidString, channel: "main", owner: store.profile,
                                           request: "fixture-live-addition", resume: false)
        guard sent else { throw RPCError("Live Pi steer did not acknowledge") }
        try Data().write(to: PiRuntime.agentDirectory.appendingPathComponent("cuet-steer-release"))
        try await wait { store.potsJobs.contains { $0.id == steering.uuidString && ["done","failed","review"].contains($0.status) } }
        guard let steered = store.potsJobs.first(where: { $0.id == steering.uuidString }), steered.run == 1,
              steered.status == "done", steered.artifacts.map(\.relativePath).contains("steered.txt"),
              store.potsJobs.filter({ $0.id == steering.uuidString || $0.id == site.uuidString }).count == 2,
              opens == 0 else { throw RPCError("The correction did not reach the original live run: \(String(describing: store.potsJobs.first { $0.id == steering.uuidString }))") }
        print("PASS durable Cuet admission, stale cancellation, isolated real Pi authoring and unrelated foreground turn, original-session continuation without replay, and active same-run steering")
    }

    @MainActor static func wait(seconds: Double = 20, line: Int = #line, condition: () -> Bool) async throws {
        let deadline = Date.now.addingTimeInterval(seconds)
        while !condition(), Date.now < deadline { try await Task.sleep(for: .milliseconds(25)) }
        guard condition() else { throw RPCError("Pots fixture did not reach expected state at line \(line)") }
    }
}
