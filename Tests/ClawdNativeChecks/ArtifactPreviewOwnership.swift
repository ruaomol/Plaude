import AppKit
import SwiftUI
import QuickLookUI
import Vision
import PiKit
@testable import Plaude

private struct PreviewHarness: View {
    @ObservedObject var store: AppStore
    var body: some View {
        Group { if let file = store.previewFile { FilePreviewPanel(file: file) } }
            .environmentObject(store)
    }
}

@main struct ArtifactPreviewOwnershipChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("Artifact preview ownership failed: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default, root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let evidence = root.appendingPathComponent("Artifacts/artifact-preview-ownership-20261115")
        try fm.createDirectory(at: evidence, withIntermediateDirectories: true)
        let folder = fm.temporaryDirectory.appendingPathComponent("artifact-preview-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let suite = "artifact-preview-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let textURL = folder.appendingPathComponent("source.md"), otherURL = folder.appendingPathComponent("other.txt")
        let sentinel = "OWNED_SOURCE_CONTENT_6271"
        try "# \(sentinel)\n\nOnly this file owns this text.\n".write(to: textURL, atomically: true, encoding: .utf8)
        try "# OTHER_FILE_CONTENT\n".write(to: otherURL, atomically: true, encoding: .utf8)
        let first = LocalArtifact(url: textURL)!, other = LocalArtifact(url: otherURL)!
        let video = LocalArtifact(url: root.appendingPathComponent("Resources/CreativeLibrary/media/shotcraft/attention-bounce.mp4"))!
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("sessions.json"))
        defer { store.shutdown() }
        store.isConnected = true
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        func wait(_ label: String, _ condition: () -> Bool) async throws {
            for _ in 0..<150 { if condition() { return }; try await Task.sleep(for: .milliseconds(25)) }
            throw RPCError("Timeout: " + label)
        }
        // Park two real AppStore conversations, then return through its normal
        // loaded-session navigation. No backend/model or user-owned files used.
        store.newConversation(.code); store.workspace = folder.path; store.sessionID = "preview-code"
        store.transcript.user("Code fixture"); store.transcript.endTurn()
        store.draft = "Code draft"; store.previewFile = first; store.previewExpanded = false
        let codeIdentity = store.artifactPreviewIdentity(for: first)
        store.newConversation(.bot)
        try require(store.previewFile == nil && !store.previewExpanded, "Code preview leaked into the Bot home")
        store.sessionID = "preview-bot"; store.transcript.user("Bot fixture"); store.transcript.endTurn()
        store.draft = "Bot draft"; store.previewFile = other; store.previewExpanded = true
        let botIdentity = store.artifactPreviewIdentity(for: other)
        await store.openSession(.init(id: "preview-code", title: "Code", cwd: folder.path, updatedAt: ""))
        try require(store.mode == .code && store.previewFile?.id == first.id && !store.previewExpanded && store.draft == "Code draft", "Returning to Code did not restore its own preview/draft")
        store.closeArtifactPreview(botIdentity); store.closeArtifactPreview(codeIdentity)
        try require(store.previewFile?.id == first.id, "A retired presentation closed the restored Code preview")
        await store.openSession(.init(id: "preview-bot", title: "Bot", cwd: folder.path, updatedAt: ""))
        try require(store.mode == .bot && store.previewFile?.id == other.id && store.previewExpanded && store.draft == "Bot draft", "Returning to Bot did not restore its own preview/draft")
        // Same path/revision on another target must still retire the old close.
        let oldBot = store.artifactPreviewIdentity(for: other)
        store.previewFile = other
        store.closeArtifactPreview(oldBot)
        try require(store.previewFile?.id == other.id, "An old close retired a new presentation of the same file")
        let beforeGallery = store.artifactPreviewIdentity(for: other)
        store.page = .artifacts; store.closeArtifactPreview(beforeGallery)
        try require(store.previewFile?.id == other.id, "An invisible preview callback cleared the source file while browsing the gallery")
        store.page = .conversation; store.closeArtifactPreview(beforeGallery)
        try require(store.previewFile?.id == other.id, "A previous gallery visit's view closed the new preview presentation")
        store.botTransport = { _ in .object(["bots": .array([]), "rooms": .array(["preview-room-a", "preview-room-b"].map { id in
            .object(["id": .string(id), "name": .string(id), "memberIDs": .array([]), "leadID": .string(""), "revision": .string("r1")]) }),
            "tasks": .array([]), "activity": .array([]), "links": .array([]), "roomLogs": .object([:]), "roomStates": .object([:])]) }
        await store.refreshBotTeam()
        store.openBotRoom("preview-room-a"); store.previewFile = first; store.previewExpanded = true
        let roomIdentity = store.artifactPreviewIdentity(for: first)
        store.openBotRoom("preview-room-b")
        try require(store.previewFile == nil, "The previous room's file covered another room")
        store.previewFile = other
        store.openBotRoom("preview-room-a")
        try require(store.previewFile?.id == first.id && store.previewExpanded, "The original room's preview was not restored")
        store.closeArtifactPreview(roomIdentity)
        try require(store.previewFile?.id == first.id, "A retired room presentation closed a restored preview")
        store.newConversation(.code); store.previewFile = first; store.previewExpanded = true
        store.mode = .chat
        try require(store.previewFile == nil && !store.previewExpanded, "A sessionless draft preview crossed execution modes")
        store.previewFile = first
        let oldProfile = store.artifactPreviewIdentity(for: first)
        store.profile = "preview-other-profile"
        try require(store.previewFile == nil, "Changing profiles retained a preview")
        store.previewFile = first; store.closeArtifactPreview(oldProfile)
        try require(store.previewFile?.id == first.id, "An old profile callback closed the current preview")
        // Reuse exactly the same SwiftUI panel while changing its file: source
        // text, copy controls and source-mode state must not enter the movie.
        let host = NSHostingView(rootView: PreviewHarness(store: store).environmentObject(InterfacePreferences(defaults: defaults)))
        let window = NSWindow(contentRect: .init(x: 30, y: 30, width: 780, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.orderOut(nil) }
        func renderedText(_ name: String? = nil) throws -> String {
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw RPCError("Could not capture the actual preview") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let image = bitmap.cgImage else { throw RPCError("Preview capture has no pixels") }
            if let name, let png = bitmap.representation(using: .png, properties: [:]) { try png.write(to: evidence.appendingPathComponent(name + ".png")) }
            let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
        func normalized(_ text: String) -> String { text.uppercased().filter { $0.isLetter || $0.isNumber } }
        try await Task.sleep(for: .milliseconds(650))
        // Dispatch only to this fixture's actual NSWindow, never to the global
        // cursor or another app. Source-mode is the second compact header icon.
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: .init(x: 59, y: host.bounds.height - 24), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            window.sendEvent(event)
        }
        try await wait("actual source code rendered", { normalized((try? renderedText()) ?? "").contains(normalized(sentinel)) })
        let sourcePixels = try renderedText("text-source")
        let textIdentity = store.artifactPreviewIdentity(for: first)
        store.previewFile = video
        try await Task.sleep(for: .milliseconds(150))
        let videoPixels = try renderedText("video")
        func views(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(views) }
        try require(views(host).compactMap { $0 as? QLPreviewView }.contains { $0.previewItem?.previewItemURL?.path == video.url.path }, "The system movie provider did not receive the current movie")
        try require(!normalized(videoPixels).contains(normalized(sentinel)), "The movie displayed the previous file's source text")
        store.closeArtifactPreview(textIdentity)
        try require(store.previewFile?.id == video.id, "A late source preview callback closed the movie")
        store.previewFile = other
        try await wait("actual next file rendered", { normalized((try? renderedText()) ?? "").contains("OTHERFILECONTENT") })
        let nextPixels = try renderedText("next-text")
        try require(!normalized(nextPixels).contains(normalized(sentinel)), "The first file's text resurfaced after another file loaded")
        try JSONSerialization.data(withJSONObject: ["source": sourcePixels, "video": videoPixels, "next": nextPixels], options: [.prettyPrinted, .sortedKeys]).write(to: evidence.appendingPathComponent("rendered-text.json"))
        // A parked file which was deleted must not return as a ghost preview.
        store.newConversation(.code); store.sessionID = "preview-deleted"
        store.transcript.user("Deleted file fixture"); store.previewFile = first
        store.newConversation(.chat); try fm.removeItem(at: textURL)
        await store.openSession(.init(id: "preview-deleted", title: "Deleted", cwd: folder.path, updatedAt: ""))
        try require(store.previewFile == nil && !store.previewExpanded, "Deleted parked file revived on session restore")
        let report: [String: Any] = ["sessionModePreviewAndDraftRestored": true, "newDraftModeIsolation": true,
            "profileIsolation": true, "roomPreviewIsolationAndRestore": true, "staleCloseRejected": true, "sameFilePresentationRetiresOldClose": true, "galleryVisitRetiresOldClose": true,
            "actualSourceToVideoDropsOldText": true, "systemProviderHasCurrentMovie": true, "actualNextTextIsFresh": true, "deletedParkedFileRejected": true]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: evidence.appendingPathComponent("ownership.json"))
        print("PASS: per-session preview restoration, mode/profile isolation, stale close, actual source-to-video rendering, and deleted parked previews")
    }
}
