import AppKit
import PiKit
@testable import Plaude

@MainActor private final class MainWindowProbe: NSWindow {
    var frontCalls = 0
    var keyCalls = 0
    override func orderFrontRegardless() { frontCalls += 1; super.orderFrontRegardless() }
    override func makeKeyAndOrderFront(_ sender: Any?) { keyCalls += 1; super.makeKeyAndOrderFront(sender) }
}
@main struct CompanionWindowOrderingChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let suite = "local.plaude.window-order-checks." + UUID().uuidString
                let defaults = UserDefaults(suiteName: suite)!
                let store = AppStore(starting: false,defaults:defaults); store.mode = .code; store.isConnected = true
                let preferences = InterfacePreferences(defaults: defaults); preferences.motion = "reduced"
                let mouse = CGPoint(x:NSScreen.main!.visibleFrame.midX,y:NSScreen.main!.visibleFrame.midY)
                let window = MainWindowProbe(contentRect: CGRect(x: mouse.x - 150, y: mouse.y - 100, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let anchor = NSView(frame: CGRect(x: 0, y: 0, width: 96, height: 76))
                window.contentView = anchor; window.orderFrontRegardless()
                let controller = DesktopClawdController(store: store, preferences: preferences,pointerLocation:{mouse})
                preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
                let panel = app.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" }!
                let pet = panel.contentView as! ClawdDesktopHitView
                precondition(panel.parent === window)
                precondition(!pet.desktopActionsEnabled && !pet.accessibilityPerformPress() && !pet.accessibilityPerformShowMenu(), "Docked Code actor exposed desktop actions")
                pet.onClick?(true); pet.onDoubleClick?()
                precondition(!app.windows.contains { ($0 as? ClawdBubbleWindow)?.isComposing == true }, "Docked actor opened quick chat")
                let front = window.frontCalls, key = window.keyCalls, frame = window.frame
                for _ in 0..<20 {
                    preferences.clawdDropTargetActive.toggle()
                    preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
                }
                try await Task.sleep(for: .milliseconds(200))
                precondition(window.frontCalls == front && window.keyCalls == key && window.frame == frame, "Passive pet refresh reordered the main window")
                pet.onDragStart?()
                precondition(panel.parent == nil, "Drag kept the main window as a parent")
                // A real drag crosses WindowServer frames. Let the detached
                // child ordering settle before querying the actual hit window.
                try await Task.sleep(for:.milliseconds(80))
                pet.onDrag?(CGPoint(x: mouse.x - 60, y: mouse.y - 60)); pet.onDragEnd?()
                preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
                precondition(panel.parent === window && !preferences.desktopClawdDetached,"Visible drop failed: hit=\(NSWindow.windowNumber(at:mouse,belowWindowWithWindowNumber:0)), main=\(window.windowNumber), visible=\(window.isVisible), space=\(window.isOnActiveSpace), occlusion=\(window.occlusionState.rawValue)")
                precondition(window.frontCalls == front && window.keyCalls == key, "Dropping a pet activated the main window")
                window.orderOut(nil)
                preferences.clawdDropTargetActive.toggle()
                preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
                try await Task.sleep(for: .milliseconds(200))
                precondition(!window.isVisible && !panel.isVisible, "A hidden main window or its child was revived")
                preferences.desktopClawdDetached = true
                try await Task.sleep(for: .milliseconds(200))
                precondition(panel.isVisible && panel.parent == nil && !window.isVisible)
                precondition(pet.desktopActionsEnabled, "Detached actor did not acquire desktop actions")
                precondition(window.frontCalls == front && window.keyCalls == key)
                store.mode = .chat
                try await Task.sleep(for: .milliseconds(200))
                precondition(panel.isVisible && panel.parent == nil && preferences.desktopClawdDetached, "Chat hid the independent desktop pet")
                store.mode = .code
                for page: SidebarPage in [.projects, .sessions, .artifacts, .scheduled, .customize] {
                    store.page = page
                    try await Task.sleep(for: .milliseconds(120))
                    precondition(panel.isVisible && panel.parent == nil, "Library page hid the desktop pet")
                }
                store.page = .conversation; store.showSettings = true
                try await Task.sleep(for: .milliseconds(120))
                precondition(panel.isVisible && panel.parent == nil, "Settings hid the desktop pet")
                store.showSettings = false
                try await Task.sleep(for: .milliseconds(200))
                precondition(panel.isVisible && panel.parent == nil && !window.isVisible, "Returning to Code failed to restore a detached pet without raising main")
                pet.onDragStart?()
                store.mode = .chat
                try await Task.sleep(for: .milliseconds(150))
                precondition(store.clawdHandDragging && panel.isVisible,"Main mode switch cancelled a desktop drag")
                preferences.desktopClawdEnabled=false
                try await Task.sleep(for:.milliseconds(150))
                precondition(!store.clawdHandDragging && !panel.isVisible,"Disabling during drag left a stuck gesture")
                controller.stop(); defaults.removePersistentDomain(forName: suite)

                let hit = ClawdDesktopHitView(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
                var singles = 0, doubles = 0, menus = 0
                hit.onClick = { _ in singles += 1 }; hit.onDoubleClick = { doubles += 1 }; hit.onMenu = { _ in menus += 1 }
                func event(_ type: NSEvent.EventType, _ time: Double, _ count: Int) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0, context: nil, eventNumber: 1, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)!
                }
                hit.mouseDown(with: event(.leftMouseDown, 0, 1)); hit.mouseUp(with: event(.leftMouseUp, 0.01, 1))
                hit.rightMouseDown(with: event(.rightMouseDown, 0.1, 1))
                try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.05))
                precondition(singles == 0 && doubles == 0 && menus == 0)
                hit.desktopActionsEnabled = true
                hit.mouseDown(with: event(.leftMouseDown, 0.2, 1)); hit.cancelGesture()
                hit.mouseUp(with: event(.leftMouseUp, 0.3, 1))
                try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.05))
                precondition(singles == 0, "A release after gesture cancellation became a click")
                hit.mouseDown(with: event(.leftMouseDown, 1, 7)); hit.mouseUp(with: event(.leftMouseUp, 1.01, 7))
                try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.05))
                precondition(singles == 1 && doubles == 0, "Stale AppKit clickCount caused an unsolicited double click")
                hit.mouseDown(with: event(.leftMouseDown, 3, 1)); hit.mouseUp(with: event(.leftMouseUp, 3.01, 1)); hit.cancelClick()
                hit.mouseDown(with: event(.leftMouseDown, 3.1, 2)); hit.mouseUp(with: event(.leftMouseUp, 3.11, 2))
                try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.05))
                precondition(singles == 2 && doubles == 0, "Cancelled drag/click history formed a double click")
                hit.mouseDown(with: event(.leftMouseDown, 5, 1)); hit.mouseUp(with: event(.leftMouseUp, 5.01, 1))
                hit.mouseDown(with: event(.leftMouseDown, 5.05, 2)); hit.mouseUp(with: event(.leftMouseUp, 5.06, 2))
                try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.05))
                precondition(singles == 2 && doubles == 1, "An intentional double click also dispatched a delayed single click")
                hit.mouseDown(with: event(.leftMouseDown, 8, 1)); hit.mouseUp(with: event(.leftMouseUp, 8.01, 1))
                hit.desktopActionsEnabled = false
                try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval + 0.05))
                precondition(singles == 2 && doubles == 1, "A pending desktop click survived docking")
                try JSONSerialization.data(withJSONObject: ["passiveRefreshDoesNotRaiseMain": "PASS", "dragStartsWithoutParent": "PASS", "dropDoesNotActivateMain": "PASS", "hiddenMainStaysHidden": "PASS", "detachedPetDoesNotReviveMain": "PASS", "staleClickCount": "PASS", "cancelledClickHistory": "PASS", "exclusiveDoubleClick": "PASS", "independentDesktopVisibility": "PASS"], options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: "Artifacts/rea/companion-window-order-checks.json"))
                print("PASS: passive ordering, drag parent lifecycle, no drop activation, hidden window stability, valid click-pair recognition")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
}
