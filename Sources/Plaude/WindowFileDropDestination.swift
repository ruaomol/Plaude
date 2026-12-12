import AppKit
import SwiftUI
import WebKit

/// Native child views own drag hit-testing. Route file drops back to the one
/// AppStore destination instead of letting WebKit navigate or NSTextView insert paths.
@MainActor final class WindowFileDropDestination {
    private static let destinations = NSMapTable<NSWindow, WindowFileDropDestination>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    weak var store: AppStore?
    var onTargeted: (Bool) -> Void = { _ in }
    private struct Admission: Equatable {
        let sequence: Int, profile: String, mode: WorkspaceMode, session: String?, target: String?
        let botHomeStep: BotHomeStep?
    }
    private var admission: Admission?
    init(store: AppStore) { self.store = store }
    static func destination(for window: NSWindow?) -> WindowFileDropDestination? { window.flatMap { destinations.object(forKey: $0) } }
    func install(in window: NSWindow) { Self.destinations.setObject(self, forKey: window) }
    func remove(from window: NSWindow) {
        if Self.destinations.object(forKey: window) === self { Self.destinations.removeObject(forKey: window) }
        end()
    }
    var accepts: Bool {
        guard let store else { return false }
        return !store.isStarting && !store.isConnecting && !store.isLoading && !store.isSubmitting && !store.libraryWorking &&
            !store.showSettings && !store.showSearch && !store.showMobileRemote && store.attachmentPreview == nil && !store.hasBlockingDialog
    }
    static func fileURLs(_ board: NSPasteboard) -> [URL] {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
    func enter(_ sender: NSDraggingInfo, target: String? = nil) -> NSDragOperation {
        guard accepts, let store, !Self.fileURLs(sender.draggingPasteboard).isEmpty else { end(); return [] }
        if admission?.sequence != sender.draggingSequenceNumber {
            admission = Admission(sequence: sender.draggingSequenceNumber, profile: store.profile, mode: store.mode, session: store.sessionID, target: target, botHomeStep: store.isBotHomePage ? store.botHomeStep : nil)
        }
        guard valid(sender.draggingSequenceNumber) else { end(); return [] }
        if let previous = admission, previous.target != target {
            admission = Admission(sequence: previous.sequence, profile: previous.profile, mode: previous.mode, session: previous.session, target: target, botHomeStep: previous.botHomeStep)
        }
        onTargeted(true); return .copy
    }
    private func valid(_ sequence: Int) -> Bool {
        guard accepts, let store, let admission else { return false }
        return admission.sequence == sequence && admission.profile == store.profile && admission.mode == store.mode && admission.session == store.sessionID && admission.botHomeStep == (store.isBotHomePage ? store.botHomeStep : nil)
    }
    func perform(_ sender: NSDraggingInfo) -> Bool {
        guard valid(sender.draggingSequenceNumber), let owner = admission, let store else { end(); return false }
        let urls = Self.fileURLs(sender.draggingPasteboard)
        end(); guard !urls.isEmpty else { return false }
        Task { @MainActor [weak self, weak store] in
            guard let self, let store, accepts, store.profile == owner.profile, store.mode == owner.mode, store.sessionID == owner.session else { return }
            guard owner.botHomeStep == (store.isBotHomePage ? store.botHomeStep : nil) else { return }
            if owner.botHomeStep != nil {
                store.addBotHomeAttachments(urls); return
            }
            if owner.mode == .code, let target = owner.target, target != store.sessionID {
                guard store.codePaneSessionIDs.contains(target) else { return }
                await store.focusCodePane(target)
                guard accepts, store.profile == owner.profile, store.mode == owner.mode, store.sessionID == target else { return }
            }
            store.catchClawd(); store.addAttachments(urls)
            if !store.attachments.isEmpty { store.page = .conversation; store.composerFocusRevision += 1 }
        }
        return true
    }
    func end() { admission = nil; onTargeted(false) }
}

struct WindowFileDropRegistration: NSViewRepresentable {
    let store: AppStore
    var onTargeted: (Bool) -> Void
    func makeNSView(context: Context) -> RegistrationView { RegistrationView(destination: WindowFileDropDestination(store: store)) }
    func updateNSView(_ view: RegistrationView, context: Context) { view.destination.store = store; view.destination.onTargeted = onTargeted }
    static func dismantleNSView(_ view: RegistrationView, coordinator: ()) { if let window = view.window { view.destination.remove(from: window) } }
    final class RegistrationView: NSView {
        let destination: WindowFileDropDestination
        private weak var registeredWindow: NSWindow?
        init(destination: WindowFileDropDestination) { self.destination = destination; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let old = registeredWindow, old !== window { destination.remove(from: old) }
            registeredWindow = window
            if let window { destination.install(in: window) }
        }
    }
}

class FileDropWebView: WKWebView {
    var fileDropSessionID: String?
    private var nativeFileDrag = false
    override init(frame: NSRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes(Array(Set(registeredDraggedTypes + [.fileURL])))
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(Array(Set(registeredDraggedTypes + [.fileURL])))
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let destination = WindowFileDropDestination.destination(for: window), !WindowFileDropDestination.fileURLs(sender.draggingPasteboard).isEmpty else { return super.draggingEntered(sender) }
        nativeFileDrag = true
        return destination.enter(sender, target: fileDropSessionID)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if nativeFileDrag { return WindowFileDropDestination.destination(for: window)?.enter(sender, target: fileDropSessionID) ?? [] }
        return super.draggingUpdated(sender)
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if nativeFileDrag { return WindowFileDropDestination.destination(for: window)?.enter(sender, target: fileDropSessionID) == .copy }
        return super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if nativeFileDrag { nativeFileDrag = false; return WindowFileDropDestination.destination(for: window)?.perform(sender) ?? false }
        return super.performDragOperation(sender)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        if nativeFileDrag { WindowFileDropDestination.destination(for: window)?.end(); nativeFileDrag = false }
        super.draggingExited(sender)
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        WindowFileDropDestination.destination(for: window)?.end(); nativeFileDrag = false
        super.concludeDragOperation(sender)
    }
}
