import AppKit
import SwiftUI
import PiKit
@testable import Plaude

/// Exercises the real motion ownership and the real native actor together.
/// No backend is started and no prompt is sent.
@MainActor private struct MischiefWorkbench: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            HStack {
                Text("Local").padding(8).codeClawdTarget("code.project", scene: .project)
                Spacer()
            }
            Text("输入消息…").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 12))
                .codeClawdTarget("code.input", scene: .patrol)
            HStack {
                Spacer()
                Text("deepseek-flash").padding(8).codeClawdTarget("code.model", scene: .model)
                Text("努力程度").padding(8).codeClawdTarget("code.effort", scene: .effort)
            }
        }.padding(40).background(Theme.canvas)
            .overlayPreferenceValue(ClawdPlayTargetKey.self) { targets in
                ClawdMischiefLayer(targets: targets)
            }
    }
}

@main struct MischiefLifecycleChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                let storeSuite="local.plaude.mischief-store."+UUID().uuidString
                let storeDefaults=UserDefaults(suiteName:storeSuite)!
                defer { storeDefaults.removePersistentDomain(forName:storeSuite) }
                let store = AppStore(starting: false,defaults:storeDefaults)
                store.isConnected = true; store.mode = .code; store.sidebarVisible = false
                let play = store.clawdPlay
                @MainActor func restored(_ id: String) -> Bool {
                    let state = play.component(for: id), m = state.motion
                    return m.offset == .zero && m.scale == CGSize(width: 1, height: 1) && m.rotation == 0 && m.visible == 1 && state.wipeWidth == 0
                }
                for action in ClawdComponentAction.allCases {
                    let id = play.begin(primary: "a", partner: "b", action: action, travel: CGSize(width: 54, height: 9), wipeWidth: 160)
                    store.clawdVisiting = true; store.clawdTrickID = "a"
                    precondition(play.update(0.73, session: id))
                    store.cancelClawdMischief()
                    precondition(restored("a") && restored("b") && !store.clawdVisiting && store.clawdTrickID == nil)
                    precondition(!play.update(1, session: id), "Cancelled animation reapplied a transform")
                }
                let old = play.begin(primary: "a", action: .wipe, wipeWidth: 160)
                play.update(0.6, session: old)
                let retreat = play.renew(session: old)!
                precondition(!play.update(1, session: old) && play.progress == 0.6)
                store.cancelClawdMischief(session: old)
                precondition(play.sessionID == retreat, "A cancelled task reset its replacement")
                let next = play.begin(primary: "c", action: .nudge)
                precondition(restored("a") && restored("b"))
                play.update(0.5, session: next)
                precondition(!play.update(.nan, session: next) && play.progress == 0.5)
                store.cancelClawdMischief(session: retreat)
                precondition(play.sessionID == next && play.progress == 0.5)
                store.cancelClawdMischief()

                let suite = "local.plaude.mischief-checks." + UUID().uuidString
                let defaults = UserDefaults(suiteName: suite)!
                let preferences = InterfacePreferences(defaults: defaults)
                let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 840, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let controller = DesktopClawdController(store: store, preferences: preferences)
                window.contentView = NSHostingView(rootView: MischiefWorkbench()
                    .environmentObject(store).environmentObject(preferences)
                    .environment(\.scenePhase, .active).environment(\.plaudeReduceMotion, false))
                window.orderFrontRegardless(); app.activate(ignoringOtherApps: true)
                let deadline = Date.now.addingTimeInterval(22)
                while !store.clawdVisiting && Date.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
                precondition(store.clawdVisiting, "The actual Code workbench never started an idle scene")
                let motionDeadline = Date.now.addingTimeInterval(15)
                while store.clawdVisiting && play.progress < 0.15 && Date.now < motionDeadline { try await Task.sleep(for: .milliseconds(50)) }
                precondition(store.clawdVisiting && play.progress >= 0.15, "Native pose readiness failed or the live scene never reached its component")
                let panel = app.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" }!
                let pet = panel.contentView as! ClawdDesktopHitView
                let actor = pet.artwork
                precondition(panel.parent === window && !pet.desktopActionsEnabled)
                // Interrupt after the native actor has moved a real component. The
                // same actor must hand over without a second return animation.
                pet.onDragStart?()
                precondition(!store.clawdVisiting && play.sessionID == nil && panel.parent == nil)
                try await Task.sleep(for: .milliseconds(800))
                precondition(!store.clawdVisiting && play.sessionID == nil)
                for id in ["code.input", "code.project", "code.model", "code.effort"] { precondition(restored(id)) }
                precondition(pet.artwork === actor && panel.contentView === pet, "Mischief handoff replaced the native actor")
                pet.onDragEnd?()
                controller.stop(); window.orderOut(nil); defaults.removePersistentDomain(forName: suite)
                try JSONSerialization.data(withJSONObject: ["allActionsRestoreComponents": "PASS", "staleFramesRejected": "PASS", "retreatOwnership": "PASS", "targetReplacementRestoresOldTargets": "PASS", "nonfiniteProgressRejected": "PASS", "realIdleScene": "PASS", "nativeDragCancelsScene": "PASS", "singleNativeActor": "PASS"], options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: "Artifacts/rea/mischief-lifecycle-checks.json"))
                print("PASS: scene ownership, full component restoration, native idle choreography and drag cancellation")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
}
