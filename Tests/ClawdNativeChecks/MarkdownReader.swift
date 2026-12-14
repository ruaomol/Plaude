import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct MarkdownReaderCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let token = "local.plaude.markdown-reader." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appending(path: token)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: token)!
        defer {
            defaults.removePersistentDomain(forName: token)
            try? FileManager.default.removeItem(at: directory)
        }
        let sample = directory.appending(path: "Guide.MD")
        let original = "# Launch checklist\n\nA **short** note.\n\n- First item\n\n| Part | Status |\n|---|---|\n| Reader | Ready |\n\n```swift\nlet ready = true\n```\n"
        try Data(("\u{feff}" + original).utf8).write(to: sample)
        let alternate = directory.appending(path: "Notes.markdown")
        try Data("Next document".utf8).write(to: alternate)
        let other = directory.appending(path: "ignored.txt")
        try Data("Other file".utf8).write(to: other)
        let growth = directory.appending(path: "grows.md")
        try Data("Small".utf8).write(to: growth)
        let initial = LocalArtifact(url: growth)!
        try Data(repeating: 65, count: 2 * 1024 * 1024 + 1).write(to: growth)
        let large = await FileTextContents.read(initial)
        precondition(large == nil)
        let alias = directory.appending(path: "alias.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: other)
        precondition(MarkdownDocumentOpening.file(alias) == nil && MarkdownDocumentOpening.file(other) == nil)
        precondition(MarkdownDocumentOpening.supports(URL(string: "https://example.invalid/readme.md")!) == false)
        let store = AppStore(starting: false, defaults: defaults)
        defer { store.shutdown() }
        guard let selected = [other, sample].first(where: MarkdownDocumentOpening.supports),
              let document = MarkdownDocumentOpening.file(selected) else { throw CocoaError(.fileReadUnknown) }
        store.presentAttachment(document)
        guard let file = store.attachmentPreview else { throw CocoaError(.fileReadUnknown) }
        precondition(file.name == sample.lastPathComponent && store.previewFile == nil)
        let loaded = await FileTextContents.read(file)
        precondition(loaded?.text == original)
        let appBefore = NSWorkspace.shared.urlForApplication(toOpen: sample)
        let host = NSHostingView(rootView: AttachmentPreview(file: file)
            .environmentObject(store).environmentObject(InterfacePreferences(defaults: defaults))
            .frame(width: 620, height: 560))
        let x = (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 100
        let window = NSPanel(contentRect: CGRect(x: x, y: 0, width: 620, height: 560),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to:
            URL(fileURLWithPath: "Artifacts/markdown-reader/reader.png"))
        store.presentAttachment(MarkdownDocumentOpening.file(alternate)!)
        precondition(store.attachmentPreview?.name == alternate.lastPathComponent)
        precondition(NSWorkspace.shared.urlForApplication(toOpen: sample) == appBefore)
        print("PASS open-document route shows built-in Markdown presentation; UTF-8 BOM, bounded reads and unchanged system default")
    }
}
