import AppKit
import ApplicationServices
@testable import PiriAssistant

/// Opt-in real AX write verification against a disposable native test window.
@main enum LiveEditor {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        if CommandLine.arguments.contains("--fixture") {
            _ = NSApp.setActivationPolicy(.regular)
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 355, height: 210),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Cuet isolated editable test"
            window.center()
            let edit = NSTextView(frame: .init(x: 18, y: 18, width: 319, height: 99))
            edit.isEditable = true
            edit.isRichText = false
            edit.string = "Before old text After"
            let body = NSScrollView(frame: .init(x: 18, y: 18, width: 319, height: 126))
            body.hasVerticalScroller = true
            body.documentView = edit
            edit.frame = .init(x: 0, y: 0, width: 305, height: 1200)
            edit.minSize = .init(width: 305, height: 1200)
            window.contentView?.addSubview(body)
            let toggle = NSButton(checkboxWithTitle: "Fixture Option", target: nil, action: nil)
            toggle.frame = .init(x: 18, y: 155, width: 240, height: 32)
            window.contentView?.addSubview(toggle)
            body.contentView.postsBoundsChangedNotifications = true
            let didMove = NSTextField(labelWithString: "Top")
            didMove.frame = .init(x: 260, y: 160, width: 85, height: 22)
            window.contentView?.addSubview(didMove)
            _ = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { event in
                if event.type == .scrollWheel {
                    print("Fixture wheel phase=\(event.phase.rawValue) delta=\(event.scrollingDeltaY) y=\(body.contentView.bounds.minY)")
                    fflush(stdout)
                }
                return event
            }
            _ = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { event in
                guard event.window === window else { return event }
                didMove.stringValue = "Secondary"
                return nil
            }
            _ = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                       object: body.contentView, queue: .main) { _ in
                MainActor.assumeIsolated {
                    print("Fixture viewport y=\(body.contentView.bounds.minY)")
                    fflush(stdout)
                    didMove.stringValue = body.contentView.bounds.minY > 10 ? "Scrolled" : "Top"
                }
            }
            window.isReleasedWhenClosed = false
            // The parent owns this private pipe. No events are sent to other apps.
            var other: NSWindow?
            FileHandle.standardInput.readabilityHandler = { input in
                guard let command = input.availableData.first else { exit(0) }
                DispatchQueue.main.async {
                    if command == 1 {
                        other = NSWindow(contentRect: .init(x: 160, y: 160, width: 280, height: 180),
                                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
                        other?.isReleasedWhenClosed = false
                        other?.makeKeyAndOrderFront(nil)
                    }
                    if command == 2 { other?.orderOut(nil); window.makeKeyAndOrderFront(nil) }
                    if command == 3 { window.close() }
                }
            }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(edit)
            edit.setSelectedRange(NSRange(location: 7, length: 8))
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard NSApp.isActive else { return }
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(edit)
                edit.setSelectedRange(NSRange(location: 7, length: 8))
            }
            withExtendedLifetime(window) { NSApp.run() }
            return
        }
        guard AXIsProcessTrusted() else { print("SKIP live editor: no AX access"); return }
        // Never prompt for permissions or interrupt recent typing/clicking.
        let state = CGEventSourceStateID.combinedSessionState
        func idle() -> Bool {
            CGEventSource.secondsSinceLastEventType(state, eventType: .keyDown) > 6 &&
                CGEventSource.secondsSinceLastEventType(state, eventType: .leftMouseDown) > 6
        }
        for _ in 0..<15 where !idle() { try await Task.sleep(for: .seconds(1)) }
        guard idle() else { print("SKIP live editor: Mac in active use"); return }
        let previous = NSWorkspace.shared.frontmostApplication
        _ = NSApp.setActivationPolicy(.accessory)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        let commands = Pipe()
        child.standardInput = commands
        child.arguments = ["--fixture"]
        try child.run()
        defer {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier {
                _ = previous?.activate(options: [])
            }
            if child.isRunning { child.terminate() }
        }
        var original: PiriVoiceWriteback.Target?
        for _ in 0..<30 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier,
               let target = PiriVoiceWriteback.capture(),
               target.windowBinding.process == child.processIdentifier, target.selectedText == "old text" {
                original = target
                break
            }
            try await Task.sleep(for: .milliseconds(90))
        }
        guard let original else {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier {
                print("Fixture bound=\(PiriVoiceWriteback.captureWindowBinding() != nil) field=\(PiriVoiceWriteback.capture() != nil)")
            }
            print("SKIP live editor: no trusted selection, running=\(child.isRunning) foreground=\(NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier)")
            return
        }
        guard await original.insert("新文本") == .inserted,
              PiriVoiceWriteback.capture()?.anchor.text == "Before 新文本 After",
              await original.insert("SHOULD NOT WRITE") == .changed,
              PiriVoiceWriteback.capture()?.anchor.text == "Before 新文本 After" else {
            throw NSError(domain: "Cuet isolated editor", code: 1,
                         userInfo: [NSLocalizedDescriptionKey: "Exact native edit or stale anchor guard did not verify"])
        }
        guard let receipt = PiriVoiceEditUndo.verified(after: original, inserted: "新文本"),
              await receipt.restore() == .inserted,
              PiriVoiceWriteback.capture()?.anchor.text == "Before old text After",
              await receipt.restore() == .changed else { throw NSError(domain: "Cuet undo", code: 4) }
        print("PASS live AX verified replacement undone exactly once")
        guard let app = NSRunningApplication(processIdentifier: child.processIdentifier) else { return }
        let session = UUID(), desktop = SharedWindowControl(), share = ScreenShare()
        defer { desktop.clearTurn(owner: session) }
        let id = try desktop.pinWindow(original.windowBinding.window.reference, in: app)
        let valid = { child.isRunning && NSWorkspace.shared.frontmostApplication?.processIdentifier == child.processIdentifier }
        func refresh() async throws -> String {
            try await desktop.observe(share, owner: session, mode: .accessibility, includeImages: false,
                includeMenus: false, requiredWindowID: id, valid: valid).text
        }
        func send(_ args: [String: Any]) async throws -> SharedWindowControl.ActionReceipt {
            try await desktop.perform(args, share: share, owner: session, sharedAllowed: { false }, valid: valid)
        }
        let halo = DesktopWindowFeedback()
        func passed(_ message: String) {
            print(message)
            fflush(stdout)
        }
        let first = try await refresh()
        let click: [String: Any] = ["kind": "click", "label": "Fixture Option"]
        let clickReceipt = try await send(click)
        let next = try await refresh()
        let again = try await send(click)
        guard clickReceipt.fullyDispatched, again.reusedActivation, first.contains("Fixture Option"), next.contains("Fixture Option") else {
            throw NSError(domain: "Cuet button delivery", code: 5)
        }
        passed("PASS isolated native checkbox, AX readback and no second click")
        print("Fixture post=\(CGPreflightPostEventAccess()) valid=\(valid())")
        for _ in 0..<8 where !idle() && valid() { try await Task.sleep(for: .seconds(1)) }
        if CGPreflightPostEventAccess(), valid(), idle() {
            let savedPointer = CGEvent(source: nil)?.location
            var expectedPointer: CGPoint?
            defer {
                if let savedPointer, valid(), let actual = CGEvent(source: nil)?.location,
                   let aim = expectedPointer,
                   hypot(aim.x - actual.x, aim.y - actual.y) < 2 {
                    CGWarpMouseCursorPosition(savedPointer)
                }
            }
            let scrolled = try await send(["kind": "scroll", "direction": "down"])
            guard scrolled.fullyDispatched, scrolled.pointerLocation != nil else {
                throw NSError(domain: "Cuet scroll dispatch", code: 6)
            }
            expectedPointer = scrolled.pointerLocation
            guard let cursor = NSApp.windows.first(where: { $0.identifier?.rawValue == "CuetActionCursor" }),
                  cursor.isVisible, cursor.ignoresMouseEvents, !cursor.canBecomeKey, !cursor.canBecomeMain,
                  valid() else { throw NSError(domain: "Cuet cursor captured focus or input", code: 8) }
            precondition(CuetActionCursor.shared.hiddenByUs)
            CuetActionCursor.shared.cancel(owner: UUID())
            precondition(cursor.isVisible)
            try await Task.sleep(for: .milliseconds(100))
            let afterScroll = try await refresh()
            guard afterScroll.contains("Scrolled") else { throw NSError(domain: "Cuet scroll readback", code: 7) }
            try await Task.sleep(for: .milliseconds(410))
            precondition(!cursor.isVisible && !CuetActionCursor.shared.hiddenByUs)
            passed("PASS isolated scroll moved viewport. Cursor passed input through, retained focus and restored visibility")
            let direct = DesktopToolbox()
            let turn = UUID()
            let directResult = await direct.scrollWindow(.init(up: true, inspect: false), in: original.windowBinding,
                owner: turn, request: "向上滚动", valid: valid)
            defer { direct.finishTurn(turn) }
            guard directResult.ok, directResult.completedTurnReply != nil, directResult.evidence != nil else {
                throw NSError(domain: "Cuet direct scroll: " + directResult.text, code: 16)
            }
            let afterDirect = try await refresh()
            guard afterDirect.contains("Top") else {
                print("Readback before: " + first + "\nAfter first: " + afterScroll + "\nAfter direct: " + afterDirect)
                fflush(stdout)
                throw NSError(domain: "Scroll did not return to top", code: 17)
            }
            passed("PASS direct scroll up without a model turn, viewport returned to top")
            let secondary: [String: Any] = ["kind": "right_click", "label": "Fixture Option"]
            let menu = try await send(secondary)
            expectedPointer = menu.pointerLocation
            try await Task.sleep(for: .milliseconds(65))
            let afterMenu = try await refresh()
            let duplicate = try await send(secondary)
            guard menu.fullyDispatched, menu.postedClickCount == 1, afterMenu.contains("Secondary"), duplicate.reusedActivation else {
                throw NSError(domain: "Cuet right click verification", code: 9)
            }
            CuetActionCursor.shared.cancel(owner: session)
            precondition(!cursor.isVisible && !CuetActionCursor.shared.hiddenByUs)
            passed("PASS isolated right click, no duplicate, cursor restored on explicit cancellation")
            if let point = CGEvent(source: nil)?.location {
                CuetActionCursor.shared.show(.click, at: point, owner: session, physical: false)
                precondition(CuetActionCursor.shared.hiddenByUs)
                CuetActionCursor.shared.cancel(owner: session)
                CuetActionCursor.shared.show(.click, at: CGPoint(x: point.x + 80, y: point.y), owner: session, physical: false)
                precondition(!CuetActionCursor.shared.hiddenByUs)
                CuetActionCursor.shared.cancel(owner: session)
                passed("PASS colocated AX cursor borrowed visibility, distant cursor stayed visible")
            }
        } else {
            print("SKIP isolated physical scroll: unavailable event posting, focus or idle time")
        }
        if valid(), DesktopWindowFeedback.primaryWindowID(for: child.processIdentifier) == id {
            func showHalo() async throws {
                halo.show(pid: child.processIdentifier, windowID: id, owner: session)
                for _ in 0..<10 where DesktopWindowFeedback.visibleWindowID == nil && valid() {
                    try await Task.sleep(for: .milliseconds(25))
                }
                guard DesktopWindowFeedback.visibleWindowID != nil else {
                    let panel = NSApp.windows.first(where: { $0.identifier == DesktopWindowFeedback.panelIdentifier })
                    let accepted = panel.map { "panelVisible=\($0.isVisible) onScreen=\($0.screen != nil)" } ?? "panel not made"
                    throw NSError(domain: "Cuet halo: \(accepted); foreground=\(valid()); matchingWindow=\(DesktopWindowFeedback.primaryWindowID(for: child.processIdentifier) == id); targetHidden=\(app.isHidden)", code: 18)
                }
            }
            try await showHalo()
            for command: UInt8 in [1, 2, 3] {
                try commands.fileHandleForWriting.write(contentsOf: Data([command]))
                let expectsTarget = command == 2
                // The other process orders its test window asynchronously.
                // Verify that the requested window transition actually happened
                // before asserting how the overlay responds to it.
                for _ in 0..<24 {
                    let same = DesktopWindowFeedback.primaryWindowID(for: child.processIdentifier) == id
                    if same == expectsTarget, expectsTarget || DesktopWindowFeedback.visibleWindowID == nil { break }
                    try await Task.sleep(for: .milliseconds(25))
                }
                guard valid() else { print("SKIP halo after focus loss"); return }
                let same = DesktopWindowFeedback.primaryWindowID(for: child.processIdentifier) == id
                guard same == expectsTarget else {
                    throw NSError(domain: "Cuet fixture window did not transition on command \(command)", code: 19)
                }
                if expectsTarget {
                    try await showHalo()
                } else {
                    guard DesktopWindowFeedback.visibleWindowID == nil else {
                        throw NSError(domain: "Cuet halo remained visible after window command \(command)", code: 20)
                    }
                    halo.show(pid: child.processIdentifier, windowID: id, owner: session)
                    try await Task.sleep(for: .milliseconds(60))
                    precondition(DesktopWindowFeedback.visibleWindowID == nil)
                }
            }
            passed("PASS halo withdrawn on same-app switch and close, stale show rejected")
        }
        passed("PASS live editor: exact selection changed once; surrounding text preserved; stale second write rejected")
    }
}
