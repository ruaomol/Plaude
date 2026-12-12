import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct CodeWorkspaceChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(0) } catch { print("FAILED: \(error)"); exit(1) }
        }
        app.run()
    }
    @MainActor static func pause(_ ms: Int = 350) async { try? await Task.sleep(for: .milliseconds(ms)) }
    @MainActor static func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    @MainActor static func snapshot(_ view: NSView, _ name: String) throws {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "Artifacts/claude-desktop-20261114/code-panels/" + name + ".png"))
    }
    @MainActor static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw NSError(domain: "CodeWorkspaceChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    @MainActor static func run() async throws {
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: "Artifacts/claude-desktop-20261114/code-panels"), withIntermediateDirectories: true)
        let suite = "local.plaude.workspace-checks." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-workspace-checks-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "# Workspace fixture\n\nReal native file preview.".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        defaults.set("zh-CN", forKey: "interfaceLocale")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: root.appendingPathComponent("index.json"))
        store.mode = .code; store.workspace = root.path; store.sessionID = "workspace-checks"; store.sessionTitle = "界面验证"
        store.transcript.user("检查文件面板与输入框")
        store.transcript.items.append(.init(kind: .assistant, text: "这是用于验证布局和真实文件交互的本地样例。"))
        store.sessions = [.init(id: "workspace-checks", title: "界面验证", cwd: root.path, updatedAt: "")]
        store.registerWorkspaceSession("workspace-checks")
        store.showInspector = true; store.showCodeChanges = true
        let preferences = InterfacePreferences()
        let view = NSHostingView(rootView: CodeWorkspaceView().environmentObject(store).environmentObject(preferences))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 800), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = view; window.title = "Plaude workspace checks"; window.orderOut(nil)
        await pause(1400)
        func surface(_ marker: String) async -> WKWebView? {
            for web in descendants(view).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("!!document.querySelector('[data-testid=\"" + marker + "\"]')")) as? Bool == true { return web }
            }
            return nil
        }
        guard let files = await surface("code-files"), let changes = await surface("code-changes") else { throw NSError(domain: "CodeWorkspaceChecks", code: 2, userInfo: [NSLocalizedDescriptionKey: "Native split panes did not mount their original renderers"]) }
        try check(files.frame.height >= 100 && changes.frame.height >= 100, "Native pane minimum heights failed")
        try check(changes.frame.height < 200, "Empty Changes filled the viewport")
        try check(files.frame.width <= 380, "Floating tools are too wide")
        let bounds = NSRect(x: 0, y: 0, width: 380, height: 240)
        try check(CodePanelOutsideClick.isOutside(NSPoint(x: -30, y: 100), bounds: bounds), "Left blank click did not dismiss")
        try check(CodePanelOutsideClick.isOutside(NSPoint(x: 80, y: -30), bounds: bounds), "Bottom blank click did not dismiss")
        try check(!CodePanelOutsideClick.isOutside(NSPoint(x: 30, y: 100), bounds: bounds), "Inside click dismissed the panel")
        try check(!CodePanelOutsideClick.isOutside(NSPoint(x: 30, y: 280), bounds: bounds), "Toolbar toggle was treated as outside")
        let transcript = descendants(view).compactMap { $0 as? WKWebView }.first { $0.url?.lastPathComponent == "index.html" }!
        let transcriptWidth = transcript.convert(transcript.bounds, to: view).width
        try check(transcriptWidth >= view.bounds.width - 2, "Floating panels still shrink the conversation: \(transcriptWidth)")
        let fileRect = files.convert(files.bounds, to: view), changeRect = changes.convert(changes.bounds, to: view)
        try check(!fileRect.intersects(changeRect), "Floating tool cards overlap")
        _ = try await files.evaluateJavaScript("[...document.querySelectorAll('[data-tree-primary]')].find(button=>button.textContent.includes('README.md')).click();void 0")
        await pause(600)
        try check(store.previewFile?.name == "README.md", "Original file row did not open native preview")
        store.previewFile = nil; await pause()
        store.codeExpandedPane = "files"; await pause(800)
        let hiddenChanges = await surface("code-changes")
        try check(hiddenChanges == nil, "Pane expansion did not isolate the requested pane")
        store.codeExpandedPane = nil; await pause()
        let restoredChanges = await surface("code-changes")
        try check(restoredChanges != nil, "Pane restore lost Changes")
        if let files = await surface("code-files") {
            _ = try await files.evaluateJavaScript("document.querySelectorAll('header button')[2].click();void 0")
        }
        await pause(800)
        guard let detached = NSApp.windows.first(where: { $0.title.hasPrefix("Files ·") }) else { throw NSError(domain: "CodeWorkspaceChecks", code: 3, userInfo: [NSLocalizedDescriptionKey: "Original pane action did not create a native window"]) }
        try check(!store.showInspector, "Detached Files was duplicated in the dock")
        detached.close(); await pause()
        try check(store.showInspector, "Closing the detached window did not restore Files")
        store.showInspector = false; store.showCodeChanges = false; await pause()
        store.draft = "单行输入与按钮对齐"; await pause()
        guard let editor = descendants(view).compactMap({ $0 as? ComposerTextView }).first else { throw NSError(domain: "CodeWorkspaceChecks", code: 4, userInfo: [NSLocalizedDescriptionKey: "Code editor missing"]) }
        let singleHeight = editor.enclosingScrollView?.frame.height ?? 0
        try check(abs(singleHeight - 32) < 1, "Single-line Code editor height is not 32 points: \(singleHeight)")
        try check(editor.textContainerInset.height == 5, "Code editor inset is not aligned with 32-point controls")
        try snapshot(view, "native-code-composer")
        store.draft = Array(repeating: "多行输入增长验证", count: 5).joined(separator: "\n"); await pause()
        try check((editor.enclosingScrollView?.frame.height ?? 0) > singleHeight + 40, "Multiline composer failed to grow")
        store.draft = ""; await pause()
        try check(abs((editor.enclosingScrollView?.frame.height ?? 0) - 32) < 1, "Composer failed to shrink after clearing")
        store.showCodeEnvironment = true; await pause(800)
        guard let rail = await surface("code-session-rail") else { throw NSError(domain: "CodeWorkspaceChecks", code: 5, userInfo: [NSLocalizedDescriptionKey: "Latest session rail missing"]) }
        let railRect = rail.convert(rail.bounds, to: view), editorRect = editor.convert(editor.bounds, to: view)
        try check(abs(railRect.width - 280) < 1, "Session rail width must remain bounded: \(railRect)")
        try check(abs(railRect.maxX - view.bounds.maxX) < 2, "Session rail left the window edge")
        try check(!railRect.intersects(editorRect), "Session rail covers the composer")
        let contextHeader = "[...document.querySelectorAll('[data-rail-card]')].find(card=>card.textContent.includes('Context')||card.textContent.includes('上下文')).querySelector('button[aria-expanded]')"
        let before = try await rail.evaluateJavaScript(contextHeader+".getAttribute('aria-expanded')") as! String
        _ = try await rail.evaluateJavaScript(contextHeader+".click();void 0");await pause(500)
        let after = try await rail.evaluateJavaScript(contextHeader+".getAttribute('aria-expanded')") as! String
        try check(before != after, "Original rail disclosure did not round-trip through native preferences")
        try snapshot(view, "native-session-rail")
        window.setContentSize(NSSize(width: 540, height: 540));await pause(600)
        guard let narrow = await surface("code-session-rail") else { throw NSError(domain: "CodeWorkspaceChecks", code: 6, userInfo: [NSLocalizedDescriptionKey: "Narrow session rail missing"]) }
        let narrowRailRect = narrow.convert(narrow.bounds, to: view)
        let currentEditor = descendants(view).compactMap({ $0 as? ComposerTextView }).first!
        try check(narrowRailRect.maxX <= view.bounds.maxX && narrowRailRect.minX >= 0, "Session rail escapes a narrow window")
        try snapshot(view, "native-narrow-rail")
        try check(!narrowRailRect.intersects(currentEditor.convert(currentEditor.bounds, to: view)), "Session rail covers the narrow composer: rail=\(narrowRailRect), editor=\(currentEditor.convert(currentEditor.bounds, to: view)), view=\(view.bounds)")
        store.showCodeEnvironment = false
        window.setContentSize(NSSize(width: 1400, height: 950))
        store.showInspector = true; store.showCodeChanges = true; store.showCodeEnvironment = true; store.showCodeTerminal = true
        await pause(1000)
        let floating = await [surface("code-files"), surface("code-changes")].compactMap { $0 }
        let rectangles = floating.map { $0.convert($0.bounds, to: view) }
        try check(rectangles.allSatisfy { abs($0.maxX - (view.bounds.maxX - 280 - 12)) < 2 }, "Floating tools are not aligned to one column")
        for i in rectangles.indices { for j in rectangles.indices where j > i {
            try check(!rectangles[i].insetBy(dx: 0.5, dy: 0.5).intersects(rectangles[j].insetBy(dx: 0.5, dy: 0.5)), "Floating panels overlap: \(rectangles)")
        }}
        try check(transcript.convert(transcript.bounds, to: view).width >= view.bounds.width - 282, "Tools took space beyond the explicit session rail")
        try snapshot(view, "native-floating-panels")
        window.setContentSize(NSSize(width: 760, height: 650)); await pause(600)
        store.codeExpandedPane = "files"; await pause(600)
        if let expanded = await surface("code-files") {
            let frame = expanded.convert(expanded.bounds, to: view)
            try check(frame.minX >= 0 && frame.maxX <= view.bounds.maxX, "Expanded floating pane escapes the viewport")
            try check(!frame.intersects(editor.convert(editor.bounds, to: view)), "Expanded floating pane covers the composer")
        }
        store.codeExpandedPane = nil; store.showCodeTerminal = false; store.showCodeEnvironment = false; await pause(600)
        try check(store.error == nil, "Native Code panel reported an error: \(store.error ?? "")")
        try snapshot(view, "native-code-panels-narrow")
        let shell = CodeShellSession(root: root.path)
        shell.start(); await pause(500)
        shell.resize("{\"cols\":90,\"rows\":20}")
        shell.send("printf 'PLAUDE_%s_OK\\n' SHELL\r"); await pause(700)
        let terminalOutput = shell.output.compactMap { Data(base64Encoded: $0.data) }.reduce(into: Data()) { $0.append($1) }
        try check(String(decoding: terminalOutput, as: UTF8.self).contains("PLAUDE_SHELL_OK"), "Native PTY shell did not execute and return output")
        shell.stop()
        store.showInspector = false; store.showCodeChanges = false; store.sessionID = nil; store.transcript.items = []
        await pause(500)
        let anchors = descendants(view).filter { String(describing: type(of: $0)).contains("MenuAnchorView") }
        try check(anchors.count >= 2 && anchors.allSatisfy { $0.hitTest(NSPoint(x: 5, y: 5)) == nil }, "Native menu anchors consume toolbar clicks")
        print("PASS: full-width transcript and non-overlapping floating tools, narrow/expanded bounds, passthrough menu anchors, native file bridge, split pane expansion/restore, detached window lifecycle, latest bounded session rail with native disclosure, visible composer, 32-point composer, multiline growth and real PTY output")
        window.close()
    }
}
