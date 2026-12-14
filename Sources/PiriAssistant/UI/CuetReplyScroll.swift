import AppKit
import SwiftUI

/// Attach to the document, leaving text selection, nested horizontal views
/// and the panel's intrinsic sizing under SwiftUI's control.
struct CuetReplyScroll<Content: View>: View {
    let turn: AnyHashable
    var followUp = false
    var footerTail: CuetReplyTail? = nil
    @ViewBuilder var content: () -> Content
    @StateObject private var localTail = CuetReplyTail()
    @CuetReducedMotion private var reduced

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content().background(ReplyDocument(tail: footerTail ?? localTail, turn: turn, followUp: followUp))
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlay(alignment: .bottom) {
            if footerTail == nil && localTail.paused {
                CuetJumpToLatest(tail: localTail).padding(.bottom, 4)
            }
        }
        .animation(reduced ? nil : CuetMotion.hover, value: localTail.paused)
    }
}

struct CuetJumpToLatest: View {
    let tail: CuetReplyTail
    @Environment(\.colorScheme) private var scheme
    @ViewState private var hovered = false
    @CuetReducedMotion private var reduced

    var body: some View {
        let palette = CuetPalette.resolve(isDark: scheme == .dark)
        Button { tail.resume() } label: {
            Image(systemName: "arrow.down")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovered ? palette.ink : palette.inkSecondary)
                .frame(width: 26, height: 26)
                .background(hovered ? palette.hoverFill : palette.subtleFill, in: Circle())
                .background(palette.page, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
        .onHover { hovered = $0 }
        .help("回到最新消息").accessibilityLabel("回到最新消息")
        .accessibilityIdentifier("cuet.reply.latest")
        .transition(reduced ? .identity : .opacity)
    }
}

@MainActor final class CuetReplyTail: NSObject, ObservableObject {
    @Published private(set) var paused = false
    private weak var scroll: NSScrollView?
    private weak var document: NSView?
    private var turn: AnyHashable?
    private var followUp = false
    private var pending = false
    private var following = true
    private var lastSize = CGSize.zero
    private var lastViewport = CGSize.zero
    private var lastGap: CGFloat = 0

    func attach(_ view: NSScrollView?, turn: AnyHashable, followUp: Bool) {
        if self.turn != turn || self.followUp != followUp {
            self.turn = turn
            self.followUp = followUp
            following = true
            lastSize = .zero
            schedule()
        }
        guard let view, let doc = view.documentView,
              view !== scroll || doc !== document else { return }
        detach()
        scroll = view
        document = doc
        doc.postsFrameChangedNotifications = true
        view.contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: doc)
        center.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: view.contentView)
        center.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: view.contentView)
        view.contentView.postsFrameChangedNotifications = true
        schedule()
    }

    func detach() {
        NotificationCenter.default.removeObserver(self)
        scroll = nil
        document = nil
        lastSize = .zero
    }

    private func distance(_ clip: NSClipView) -> CGFloat {
        max(0, clip.isFlipped ? clip.documentRect.maxY - clip.bounds.maxY : clip.bounds.minY - clip.documentRect.minY)
    }

    @objc private func resized() { schedule() }

    @objc private func moved() {
        guard let clip = scroll?.contentView else { return }
        let gap = distance(clip)
        // Layout growth can move the bottom by hundreds of points in one pass.
        // Only an offset change with stable geometry signals reading history.
        if lastSize == clip.documentRect.size, lastViewport == clip.bounds.size {
            if gap <= 4 { following = true }
            else if gap > lastGap + 0.25 { following = false }
            else if !following && gap < lastGap && gap < 16 { following = true }
        }
        lastGap = gap
        schedule()
    }

    func resume() {
        following = true
        schedule()
    }

    private func schedule() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in self?.settle() }
    }

    private func settle() {
        pending = false
        guard let scroll, let document, document === scroll.documentView else { return }
        let clip = scroll.contentView
        lastSize = clip.documentRect.size
        lastViewport = clip.bounds.size
        let gap = distance(clip)
        if gap <= 4 { following = true }
        let readingHistory = !following
        if paused != readingHistory { paused = readingHistory }
        lastGap = gap
        guard following, gap > 0.5, clip.bounds.height > 0 else { return }
        let target = clip.bounds.offsetBy(dx: 0, dy: clip.isFlipped ? gap : -gap)
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        scroll.reflectScrolledClipView(clip)
        lastGap = distance(clip)
    }
}

private struct ReplyDocument: NSViewRepresentable {
    let tail: CuetReplyTail
    let turn: AnyHashable
    let followUp: Bool
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {
        view.bind = { [weak tail] scroll in tail?.attach(scroll, turn: turn, followUp: followUp) }
        view.bind?(view.enclosingScrollView)
    }
    static func dismantleNSView(_ view: Marker, coordinator: ()) { view.bind = nil }
    final class Marker: NSView {
        var bind: ((NSScrollView?) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            bind?(enclosingScrollView)
        }
    }
}
