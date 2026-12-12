import SwiftUI
import UniformTypeIdentifiers

extension View {
    func wholeWindowFileDrop(store: AppStore) -> some View { modifier(WindowFileDrop(store: store)) }
}

/// One destination for the entire window, including the sidebar and native editor.
/// Loading a drop only attaches it; sending it still requires the user's send action.
private struct WindowFileDrop: ViewModifier {
    @ObservedObject var store: AppStore
    @ViewState private var targeted = false
    private var accepts: Bool { !store.isStarting && !store.isConnecting && !store.isLoading && !store.isSubmitting && !store.libraryWorking && !store.showSearch && !store.showSettings && !store.showMobileRemote && store.attachmentPreview == nil && !store.hasBlockingDialog }
    func body(content: Content) -> some View {
        content
            .background(WindowFileDropRegistration(store: store, onTargeted: { targeted = $0 }).allowsHitTesting(false))
            .overlay { if targeted && accepts { FileDropCurtain().allowsHitTesting(false).transition(.opacity) } }
            .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
                guard accepts else { return false }
                let profile = store.profile, mode = store.mode, session = store.sessionID
                store.catchClawd()
                Task { @MainActor in
                    var urls: [URL] = []
                    for provider in providers {
                        let url: URL? = await withCheckedContinuation { continuation in
                            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
                        }
                        if let url, url.isFileURL { urls.append(url) }
                    }
                    guard !urls.isEmpty, accepts, store.profile == profile, store.mode == mode, store.sessionID == session else { return }
                    store.addAttachments(urls)
                    if !store.attachments.isEmpty { store.page = .conversation; store.composerFocusRevision += 1 }
                }
                targeted = false
                return true
            }
    }
}

private struct FileDropCurtain: View {
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewState private var drawn = false
    var body: some View {
        ZStack {
            Theme.canvas.opacity(0.94)
            VStack(spacing: 18) {
                DropFileDrawing().trim(from: 0, to: drawn ? 1 : 0)
                    .stroke(Theme.text, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .frame(width: 76, height: 96)
                Text("把文件放到这里").font(Theme.sans(19))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine).accessibilityLabel("把文件放到这里，添加到消息附件")
            .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.42)) { drawn = true } }
    }
}

/// A deliberately uneven pen outline, rather than a large system file glyph.
private struct DropFileDrawing: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0.11,0.04),(0.64,0.045),(0.92,0.29),(0.94,0.96),(0.08,0.95),(0.11,0.04)]
        var p = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX+x*rect.width,y:rect.minY+y*rect.height) }
        p.move(to: point(points[0].0, points[0].1))
        for (x,y) in points.dropFirst() { p.addLine(to: point(x,y)) }
        p.move(to: point(0.64,0.045)); p.addLine(to: point(0.67,0.30)); p.addLine(to: point(0.92,0.29))
        p.move(to: point(0.34,0.60)); p.addLine(to: point(0.70,0.59))
        p.move(to: point(0.52,0.44)); p.addLine(to: point(0.51,0.76))
        return p
    }
}
