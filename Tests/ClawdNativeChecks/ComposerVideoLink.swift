import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct ComposerVideoLinkChecks {
    private final class TestPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor private static func run() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "local.plaude.video-link." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let board = NSPasteboard.withUniqueName()
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"))
        let preferences = InterfacePreferences(defaults: defaults)
        let panel = TestPanel(contentRect: .init(x: 64, y: 64, width: 428, height: 360),
                              styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer {
            panel.orderOut(nil)
            board.releaseGlobally()
            store.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }

        for (mode, home, setup) in [(WorkspaceMode.chat, false, false), (.code, false, false),
                                    (.bot, false, false), (.bot, true, false), (.bot, true, true)] {
            store.mode = mode
            store.page = home ? .botHome : .conversation
            if home { store.prepareBotHome() }
            store.botHomeStep = setup ? .task : .welcome
            store.draft = ""
            store.botSetup.goal = ""
            store.isConnected = true
            let view: AnyView
            if setup {
                panel.setContentSize(.init(width: 520, height: 640))
                view = AnyView(BotHomeView())
            }
            else if home { view = AnyView(BotHomeComposer(focused: .constant(false))) }
            else if mode == .code { view = AnyView(CodeComposerView(home: false, branch: "")) }
            else { view = AnyView(ComposerView()) }
            let host = NSHostingView(rootView: view.padding(20).environmentObject(store).environmentObject(preferences))
            panel.contentView = host
            panel.makeKeyAndOrderFront(nil)

            let input = try await wait(setup ? "Bot first-task native editor" : "native editor") {
                allViews(host).compactMap { $0 as? ComposerTextView }.first {
                    $0.isEditable && (!setup || $0.accessibilityIdentifier() == "bot-setup-task")
                }
            }
            guard panel.makeFirstResponder(input) else { throw RPCError("Native editor did not take focus") }
            let url = "https://www.bilibili.com/video/BV1cj411X7gY/?trackid=qa.keep-17&spm_id_from=fixture#start"
            let share = "看完这段\(url)，然后总结"
            let prose = "看完这段，然后总结"
            var outgoing: String { home ? store.botSetup.goal : store.draft }
            func paste(_ text: String) throws {
                board.clearContents()
                board.setString(text, forType: .string)
                guard try ComposerClipboard.files(from: board, directory: folder) == nil else {
                    throw RPCError("Native video paste entered the file import path")
                }
                _ = input.readSelection(from: board, type: .string)
            }
            func hasOriginalVideo() -> Bool {
                VideoLink.inText(outgoing).map(\.url.absoluteString) == [url]
            }
            input.undoManager?.removeAllActions()
            try paste(url)
            _ = try await wait("video-only native paste \(mode) home=\(home) setup=\(setup)") {
                let canSubmit = setup
                    ? node("bot-home-primary", in: host).flatMap { value($0, "accessibilityLabel") as? String } == InterfaceLanguage.text("创建并开始")
                    : home ? store.canSubmitBotHome : store.canSend
                return input.string.isEmpty && outgoing == url && canSubmit &&
                    node("composer-video-link", in: host) != nil ? true : nil
            }
            if mode == .chat {
                try await Task.sleep(for: .milliseconds(50))
                guard let undo = input.undoManager, undo.canUndo else { throw RPCError("Card paste could not be undone") }
                undo.undo()
                _ = try await wait("card paste undo") {
                    input.string.isEmpty && outgoing.isEmpty && node("composer-video-link", in: host) == nil ? true : nil
                }
                guard undo.canRedo else { throw RPCError("Card paste could not be redone") }
                undo.redo()
                _ = try await wait("card paste redo") {
                    input.string.isEmpty && outgoing == url && node("composer-video-link", in: host) != nil ? true : nil
                }
                let newText = "写一个摘要"
                input.insertText(newText, replacementRange: NSRange(location: 0, length: 0))
                _ = try await wait("typing after card-only paste") {
                    input.string == newText && hasOriginalVideo() ? true : nil
                }
                let replacement = "换成三句话"
                input.selectAll(nil)
                input.insertText(replacement, replacementRange: NSRange(location: NSNotFound, length: 0))
                _ = try await wait("select-all rewrites prose without removing the card") {
                    input.string == replacement && hasOriginalVideo() && node("composer-video-link", in: host) != nil ? true : nil
                }
            }
            if mode == .code {
                store.isRunning = true
                store.queueCodePrompt()
                guard let queued = store.queuedPrompts.last, queued.text == url, queued.files.isEmpty else {
                    throw RPCError("Code queue lost the original video URL or sent it as a file")
                }
                store.editQueuedPrompt(queued)
                store.isRunning = false
                _ = try await wait("restore queued card to draft") {
                    input.string.isEmpty && outgoing == url && node("composer-video-link", in: host) != nil ? true : nil
                }
            }
            if home { store.botSetup.goal = "" } else { store.draft = "" }
            _ = try await wait("clear draft and card before mixed paste") {
                input.string.isEmpty && node("composer-video-link", in: host) == nil ? true : nil
            }
            try paste(share)
            let card = try await wait("video card \(mode) home=\(home) setup=\(setup)") { node("composer-video-link", in: host) }
            guard input.string == prose, outgoing == share else {
                throw RPCError("The editor duplicated the URL or changed the outgoing draft")
            }
            if mode == .chat {
                let help = (value(card, "accessibilityHelp") ?? card.accessibilityAttributeValue(.help)) as? String
                guard help == url else { throw RPCError("Card hover did not expose the original URL") }
            }
            if let frame = value(card, "accessibilityFrame") as? NSRect, !frame.isEmpty {
                let inputFrame = panel.convertToScreen(input.convert(input.visibleRect, to: nil))
                guard frame.midY > inputFrame.midY else { throw RPCError("Video tile was not above the input") }
            }
            if mode == .chat {
                let link = VideoLink.inText(share)[0]
                input.setSelectedRange(.init(location: prose.utf16.count, length: 0))
                input.setMarkedText("ni", selectedRange: .init(location: 2, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
                store.removeComposerVideoLink(link)
                guard input.hasMarkedText(), store.draft == share else { throw RPCError("Video removal disturbed native IME input") }
                input.setMarkedText("", selectedRange: .init(location: 0, length: 0), replacementRange: input.markedRange())
                input.unmarkText()
                let file = folder.appendingPathComponent("notes.txt")
                try Data("notes".utf8).write(to: file)
                store.addAttachments([file])
                _ = try await wait("video and file coexist") {
                    node("composer-video-link", in: host) != nil && store.attachments.map(\.url) == [file] ? true : nil
                }
                if let screenshot = CommandLine.arguments.dropFirst().first {
                    await store.videoLinkPreviews.load(link)
                    try await Task.sleep(for: .milliseconds(220))
                    host.layoutSubtreeIfNeeded()
                    if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: bitmap)
                        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: screenshot))
                    }
                }
            }
            let remove = try await wait("remove video link") { node("composer-video-link-remove", in: host) }
            guard (remove as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Video remove action did not activate") }
            _ = try await wait("exact removal and focus") {
                input.string == prose && outgoing == prose && panel.firstResponder === input &&
                    node("composer-video-link", in: host) == nil ? true : nil
            }
            if mode == .chat {
                guard store.attachments.count == 1 else { throw RPCError("Removing a video disturbed a real file attachment") }
                store.attachments = []
            }
        }
        print("PASS: Chat/Code/Bot/Home and first-task card-only paste, original URL help and queue payload, prose edits, undo/redo, IME, files and focus")
    }

    @MainActor private static func wait<T>(_ name: String, find: () -> T?) async throws -> T {
        for _ in 0..<140 {
            if let result = find() { return result }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw RPCError("Timed out waiting for \(name)")
    }

    @MainActor private static func allViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { allViews($0) } }

    @MainActor private static func value(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }

    @MainActor private static func node(_ id: String, in object: NSObject) -> NSObject? {
        if value(object, "accessibilityIdentifier") as? String == id { return object }
        let children = (value(object, "accessibilityChildren") ?? object.accessibilityAttributeValue(.children)) as? [NSObject] ?? []
        return children.lazy.compactMap { node(id, in: $0) }.first
    }
}
