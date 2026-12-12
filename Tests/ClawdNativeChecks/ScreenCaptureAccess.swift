import AppKit
import ScreenCaptureKit
@testable import Plaude

@main struct ScreenCaptureAccessChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let visible = NSWindow(contentRect: NSRect(x: 60,y: 60,width: 240,height: 120),styleMask:[.titled],backing:.buffered,defer:false)
        let hidden = NSWindow(contentRect: visible.frame,styleMask:[.titled],backing:.buffered,defer:false)
        let panel = NSPanel(contentRect: visible.frame,styleMask:[.titled],backing:.buffered,defer:false)
        visible.orderBack(nil); panel.orderBack(nil)
        defer { visible.orderOut(nil); panel.orderOut(nil) }
        precondition(ClawdScreenCaptureAccess.verificationWindow(main:nil,windows:[hidden,panel,visible]) === visible,"A visible background document window must remain verifiable without mainWindow")
        precondition(ClawdScreenCaptureAccess.verificationWindow(main:nil,windows:[hidden,panel]) == nil,"Hidden windows and floating panels are not the verification target")
        var hint = false, captures = 0, deny = false
        let denied = NSError(domain:SCStreamErrorDomain,code:SCStreamError.Code.userDeclined.rawValue)
        let access = ClawdScreenCaptureAccess(preflight:{hint},capture:{
            captures += 1
            if deny { throw denied }
        })
        precondition(!access.systemHint)
        try await access.verifyWindow()
        precondition(captures == 1,"Legacy preflight blocked an actual capture")
        hint = true; deny = true
        do { try await access.verifyWindow(); preconditionFailure("A hint admitted a failed capture") }
        catch { precondition(ClawdScreenCaptureAccess.isPermissionFailure(error)) }
        precondition(captures == 2)
        precondition(ClawdScreenCaptureAccess.message(for:denied) == ClawdScreenCaptureAccess.unavailable)
        let other = NSError(domain:"owned-fixture",code:1,userInfo:[NSLocalizedDescriptionKey:"Capture target disappeared"])
        precondition(ClawdScreenCaptureAccess.message(for:other) == "Capture target disappeared")
        let delayed = ClawdScreenCaptureAccess(preflight:{false},capture:{ try? await Task.sleep(for:.milliseconds(30)) })
        let pending = Task { try await delayed.verifyWindow() }
        await Task.yield(); pending.cancel()
        do { try await pending.value; preconditionFailure("Cancelled verification admitted capture") }
        catch is CancellationError {}
        print("PASS: visible background window resolves without focus; false preflight does not block real capture; true preflight cannot mask capture denial; cancelled results and unrelated errors preserved")
    }
}
