import SwiftUI
import PiKit

/// The transaction lives in AppStore, independently of its presentation host.
struct AppConfirmationRequest:Identifiable {
    struct Field {
        var label:String
        var value:String = ""
        var maximum:Int = 200
    }
    let id=UUID()
    var host="main"
    var title:String
    var message:String = ""
    var detail:String = ""
    var confirmLabel:String
    var destructive=false
    var field:Field?
    /// Immutable target of this transaction, independent of navigation/roster refreshes.
    var bot:BotCoworker?
    var onCancel:(@MainActor ()->Void)? = nil
    var didComplete:(@MainActor ()->Void)? = nil
    var action:@MainActor (String) async throws->Void
}

extension AppStore {
    var hasBlockingDialog:Bool { confirmation != nil || !sessionDeletion.isEmpty }
    func presentConfirmation(_ request:AppConfirmationRequest) {
        guard confirmation == nil,sessionDeletion.isEmpty else { return }
        confirmationError=nil;confirmation=request
    }
    func cancelConfirmation(id:String?=nil) {
        guard !confirmationPending,id == nil || confirmation?.id.uuidString == id else { return }
        let cancelled = confirmation
        confirmation=nil;confirmationError=nil
        cancelled?.onCancel?()
        composerFocusRevision += 1
    }
    func confirmAction(id:String,value:String) async->Bool {
        guard !confirmationPending,let request=confirmation,request.id.uuidString == id else { return false }
        let value=value.trimmingCharacters(in:.whitespacesAndNewlines)
        if let field=request.field,(value.isEmpty || value.count>field.maximum) {
            confirmationError=InterfaceLanguage.format("请输入 1–%d 个字符。",field.maximum);return false
        }
        confirmationPending=true;confirmationError=nil
        defer { confirmationPending=false }
        do {
            try await request.action(value)
            if confirmation?.id == request.id { confirmation=nil;composerFocusRevision += 1 }
            playInterfaceCue(request.destructive ? .deleteArchive : .allow)
            request.didComplete?()
            return true
        } catch {
            if confirmation?.id == request.id { confirmationError=error.localizedDescription }
            return false
        }
    }
    func cancelSessionDeletion() {
        guard !sessionDeletionPending else { return }
        sessionDeletion=[];composerFocusRevision += 1
    }
}

/// Retain the document through the source component's exit transition. The
/// main host is prewarmed; opening a dialog never starts another web process.
private struct AppConfirmationHost:ViewModifier {
    @EnvironmentObject private var store:AppStore
    let host:String
    @ViewState private var visible=false
    private var presented:Bool { store.confirmation?.host == host || host == "main" && !store.sessionDeletion.isEmpty }
    func body(content:Content)->some View {
        content.disabled(visible).accessibilityHidden(visible)
            .overlay {
                SidebarWebSurface(role:"confirmation",filter:host)
                    .opacity(visible ? 1:0).allowsHitTesting(visible).accessibilityHidden(!visible)
            }
            .interactiveDismissDisabled(visible)
            .task(id:presented) {
                if presented { visible=true }
                else {
                    try? await Task.sleep(for:.milliseconds(280))
                    if !Task.isCancelled { visible=false }
                }
            }
            .onDisappear { if presented,host != "main" { store.cancelConfirmation() } }
    }
}
extension View {
    func appConfirmationHost(_ host:String="main")->some View { modifier(AppConfirmationHost(host:host)) }
}
