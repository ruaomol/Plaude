import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct ArtifactLibraryChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fatalError("Artifact library regression: \(error)") }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default, root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let filesOnly = PlaudeEdition.isPublic || CommandLine.arguments.contains("--public")
        let evidence = root.appendingPathComponent(filesOnly ? "Artifacts/artifact-public" : "Artifacts/bot-refinement-20261115")
        try fm.createDirectory(at: evidence, withIntermediateDirectories: true)
        let folder = fm.temporaryDirectory.appendingPathComponent("artifact-index-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let suite = "artifact-index-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let report = folder.appendingPathComponent("REPORT.md"), other = folder.appendingPathComponent("README.md")
        try "# Actual report\n\nThis preview comes from the file on disk.\n\n## Results\nFiles and indexes stay in sync.\n".write(to: report, atomically: true, encoding: .utf8)
        try "# Retained document\n\nAn unrelated file must survive cleanup.\n".write(to: other, atomically: true, encoding: .utf8)
        let first = LocalArtifact(url: report)!, retained = LocalArtifact(url: other)!
        defaults.set([first.id, retained.id], forKey: "independentArtifactPaths")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("sessions.json"))
        store.previewFile = first
        try fm.removeItem(at: report)
        store.page = .artifacts
        precondition(store.artifactLibrary.map(\.id) == [retained.id] && store.previewFile == nil, "Opening gallery retained deleted file or preview")
        precondition(defaults.stringArray(forKey: "independentArtifactPaths") == [retained.id], "Cleanup did not persist")
        try fm.removeItem(at: other)
        await store.refreshArtifactLibrary()
        precondition(store.artifactLibrary.isEmpty && defaults.stringArray(forKey: "independentArtifactPaths") == [], "Deleting last file left a ghost card")
        let reloaded = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("sessions.json"))
        precondition(reloaded.artifactLibrary.isEmpty, "Restart revived deleted cards")
        try "# Updated report\n\nA real local document preview.\n\n## Verification\nThe card shows the first page of the file.\n".write(to: report, atomically: true, encoding: .utf8)
        let updated = LocalArtifact(url: report)!
        store.reconcileArtifactLibrary(discovered: [updated, updated])
        precondition(store.artifactLibrary.count == 1 && store.artifactLibrary[0].revision != first.revision, "Recreated file retained old revision or duplicated")
        let source = try await ArtifactThumbnail.dataURL(for: updated).unwrap("Missing text page")
        let data = Data(base64Encoded: source.components(separatedBy: ",")[1])!
        try data.write(to: evidence.appendingPathComponent("document-thumbnail.png"))
        precondition(NSBitmapImageRep(data: data)?.pixelsWide == 960)
        let second: LocalArtifact
        if filesOnly {
            try "# Another local file".write(to: other, atomically: true, encoding: .utf8)
            second = LocalArtifact(url: other)!
        } else {
            second = LocalArtifact(url: root.appendingPathComponent("Resources/CreativeLibrary/media/shotcraft/attention-bounce.mp4"))!
            let poster = try await ArtifactThumbnail.dataURL(for: second).unwrap("Missing actual video frame")
            try Data(base64Encoded: poster.components(separatedBy: ",")[1])!.write(to: evidence.appendingPathComponent("video-thumbnail.png"))
        }
        store.reconcileArtifactLibrary(discovered: [second])
        let view = CommandLine.arguments.contains("--public") ? ArtifactsLibraryView(inspirationAvailable: false) : ArtifactsLibraryView()
        let host = NSHostingView(rootView: view.environmentObject(store))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1000, height: 780), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderOut(nil)
        func web(_ view: NSView) -> WKWebView? { (view as? WKWebView) ?? view.subviews.compactMap(web).first }
        var surface: WKWebView?
        for _ in 0..<400 {
            if let w = web(host), (try? await w.evaluateJavaScript("(()=>{const images=[...document.querySelectorAll('.desktop-artifact-thumbnail img')];return images.length===2&&images.every(i=>i.complete&&i.naturalWidth>0)})()")) as? Bool == true { surface = w; break }
            try await Task.sleep(for: .milliseconds(35))
        }
        guard let surface else { throw RPCError("Gallery failed to display both previews") }
        let errors = try await surface.evaluateJavaScript("window.plaudeDesktopErrors") as? [String] ?? []
        precondition(errors.isEmpty, "Gallery errors: \(errors)")
        let tabCount = try await surface.evaluateJavaScript("document.querySelectorAll('.desktop-artifact-gallery [role=tab]').length") as? Int
        precondition(tabCount == (filesOnly ? 1 : 3), "Unexpected edition tabs: \(String(describing: tabCount))")
        let ready = try await surface.evaluateJavaScript("!!document.querySelector('.desktop-artifact-gallery[data-creative-tab=files]') && document.querySelectorAll('.artifact-category').length === 3 && !document.querySelector('.desktop-artifact-gallery [role=alert]')") as? Bool
        precondition(ready == true, "Missing creation controls or unexpected library error")
        let sizes = try await surface.evaluateJavaScript("[...document.querySelectorAll('.desktop-artifact-thumbnail img')].map(i=>({width:i.clientWidth,height:i.clientHeight,natural:i.naturalWidth,parents:[i,i.parentElement,i.parentElement.parentElement,i.parentElement.parentElement.parentElement].map(e=>({class:e.className,rect:{width:e.getBoundingClientRect().width,height:e.getBoundingClientRect().height},opacity:getComputedStyle(e).opacity,display:getComputedStyle(e).display}))}))") as! [[String: Any]]
        precondition(sizes.allSatisfy { ($0["width"] as? Int ?? 0) > 128 && ($0["height"] as? Int ?? 0) > 64 }, "Preview frames have no visible area")
        try JSONSerialization.data(withJSONObject: sizes, options: [.prettyPrinted, .sortedKeys]).write(to: evidence.appendingPathComponent("thumbnail-layout.json"))
        let shot = try await surface.takeSnapshot(configuration: nil)
        try NSBitmapImageRep(data: shot.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: evidence.appendingPathComponent("artifact-gallery.png"))
        // A visible gallery must also learn about deletions outside AppStore.
        try fm.removeItem(at: report)
        for _ in 0..<100 {
            if !store.artifactLibrary.contains(where: { $0.id == updated.id }) { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        precondition(!store.artifactLibrary.contains { $0.id == updated.id }, "Visible gallery did not observe an external deletion")
        let clicked = try await surface.evaluateJavaScript("(()=>{const name='\(filesOnly ? "README.md" : "attention-bounce.mp4")';const link=[...document.querySelectorAll('a,button')].find(e=>e.getAttribute('aria-label')===name||e.textContent.trim().startsWith(name)||document.getElementById(e.getAttribute('aria-labelledby'))?.textContent.trim()===name);if(!link)return false;link.click();return true})()") as? Bool == true
        precondition(clicked, "No original file-card open control")
        for _ in 0..<100 {
            if store.previewFile?.id == second.id && store.page == .conversation { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(store.previewFile?.id == second.id && store.mode == .chat && store.page == .conversation, "File ID/revision action failed to open its actual file in the source mode")
        window.orderOut(nil)
        print("PASS: empty discovery/last-file deletion, preview invalidation, durable cleanup/restart, unrelated files, recreation/revision, real thumbnails, edition tabs and creation controls, WebKit file-card open with exact ID/revision and external deletion refresh")
    }
}
private extension Optional {
    func unwrap(_ message: String) throws -> Wrapped { guard let value = self else { throw RPCError(message) }; return value }
}
