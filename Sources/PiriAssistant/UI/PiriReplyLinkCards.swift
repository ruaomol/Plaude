import AppKit
import LinkPresentation
import SwiftUI
import UniformTypeIdentifiers

/// Shows verified links without letting their rows take over the conversation timeline.
@MainActor
struct PiriReplySourceStrip: View {
    let entries: [PiriReplyLinks.Entry]
    var showsInlinePreview = false
    var loadsInlineMedia = false
    var pasteboard: NSPasteboard = .general
    var onOpen: () -> Void = {}
    var onCopy: () -> Void = {}
    var onPopoverHover: (Bool) -> Void = { _ in }

    @ViewState private var showsSources = false
    @ViewState private var hovered = false
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    fileprivate static let popovers = NSHashTable<PiriReplySourcePopoverWindow>.weakObjects()

    private static var visiblePopovers: [PiriReplySourcePopoverWindow] {
        popovers.allObjects.filter { $0.window?.isVisible == true && $0.window?.ignoresMouseEvents == false }
    }

    static var isPopoverVisible: Bool {
        !visiblePopovers.isEmpty
    }

    static func containsPopover(at point: CGPoint) -> Bool {
        visiblePopovers.contains { $0.window?.frame.contains(point) == true }
    }

    static func dismissPopover() -> Bool {
        let visible = visiblePopovers
        guard let popover = visible.first(where: { $0.window?.isKeyWindow == true }) ?? visible.first else { return false }
        popover.close()
        return true
    }

    var body: some View {
        if let first = entries.first {
            if showsInlinePreview, PiriWebSearch.validatedPublicURL(first.url.absoluteString) != nil {
                VStack(alignment: .leading, spacing: 6) {
                    sourceButton
                    PiriInlineSourcePreview(entry: first, loadsMedia: loadsInlineMedia)
                        .id(first.id)
                }
            } else {
                sourceButton
            }
        }
    }

    private var sourceButton: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return Button {
            showsSources.toggle()
        } label: {
            HStack(spacing: 5) {
                if !showsInlinePreview {
                    Image(systemName: "link")
                        .font(.system(size: 10, weight: .semibold))
                }
                if showsInlinePreview, let host = entries.first?.url.host(percentEncoded: false) {
                    Text(verbatim: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if entries.count > 1 {
                        Text("+\(entries.count - 1)")
                            .foregroundStyle(palette.inkMuted)
                            .monospacedDigit()
                    }
                } else {
                    Text("来源 \(entries.count)").monospacedDigit()
                }
                if !showsInlinePreview {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .rotationEffect(.degrees(showsSources && !reduceMotion ? 180 : 0))
                        .accessibilityHidden(true)
                }
            }
            .font(CuetFont.sans(showsInlinePreview ? 12 : 11.5, weight: .medium))
            .foregroundStyle(hovered || showsSources ? palette.ink : palette.inkMuted)
            .padding(.horizontal, showsInlinePreview ? 10 : 8)
            .frame(minHeight: 24)
            .background(
                showsSources ? palette.selected : (hovered ? palette.hoverFill : (showsInlinePreview ? palette.card : .clear)),
                in: Capsule(style: .continuous)
            )
            .overlay {
                if showsInlinePreview {
                    Capsule(style: .continuous).strokeBorder(palette.controlBorder, lineWidth: 0.65)
                }
            }
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.96))
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.22), value: showsSources)
        .help("查看来源")
        .accessibilityLabel("来源")
        .accessibilityValue("\(entries.count) 个链接")
        .popover(isPresented: $showsSources, arrowEdge: .bottom) {
            sources
        }
    }

    private var sources: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return VStack(alignment: .leading, spacing: 8) {
            Text("来源")
                .font(CuetFont.sans(12.5, weight: .semibold))
                .foregroundStyle(palette.ink)
                .padding(.horizontal, 3)
                .accessibilityAddTraits(.isHeader)

            ScrollView {
                PiriReplyLinkCards(entries: entries, pasteboard: pasteboard, onOpen: onOpen, onCopy: onCopy)
            }
            .frame(height: min(222, CGFloat(entries.count) * 52 - 6))
        }
        .padding(12)
        .frame(width: 306)
        .background(palette.page)
        .onHover(perform: onPopoverHover)
        .onDisappear { onPopoverHover(false) }
        .background(PiriReplySourcePopoverAnchor { showsSources = false }.allowsHitTesting(false))
    }
}

private struct PiriInlineSourcePreview: View {
    let entry: PiriReplyLinks.Entry
    let loadsMedia: Bool

    @CuetReducedMotion private var reduceMotion
    @ViewState private var dismissed = false
    @ViewState private var metadata: LPLinkMetadata? = nil

    private static let cache: NSCache<NSURL, LPLinkMetadata> = {
        let cache = NSCache<NSURL, LPLinkMetadata>()
        cache.countLimit = 32
        return cache
    }()

    private var shouldFetch: Bool {
        if dismissed { return false }
        let directImage = UTType(filenameExtension: entry.url.pathExtension)?.conforms(to: .image) == true
        return loadsMedia || directImage
    }

    private var hasRichMedia: Bool {
        guard let metadata, !dismissed else { return false }
        return metadata.imageProvider != nil || metadata.videoProvider != nil
    }

    var body: some View {
        Group {
            if let metadata, hasRichMedia {
                PiriNativeLinkPreview(metadata: metadata)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                dismissed = true
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.88))
                        .piriPaper(in: .circle)
                        .padding(7)
                        .help("收起链接预览")
                        .accessibilityLabel("收起链接预览")
                    }
                    .piriReplyInset(cornerRadius: 16)
                    .transition(.piriCardReveal(reduceMotion: reduceMotion))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: hasRichMedia)
        .task(id: shouldFetch) {
            guard metadata == nil else { return }
            if let cached = Self.cache.object(forKey: entry.url as NSURL) {
                metadata = cached
                return
            }
            guard shouldFetch else { return }
            let provider = LPMetadataProvider()
            provider.timeout = 8
            do {
                let result = try await withTaskCancellationHandler {
                    try await provider.startFetchingMetadata(for: entry.url)
                } onCancel: {
                    provider.cancel()
                }
                guard !Task.isCancelled else { return }
                Self.cache.setObject(result, forKey: entry.url as NSURL)
                metadata = result
            } catch {
                return
            }
        }
    }
}

private struct PiriNativeLinkPreview: NSViewRepresentable {
    let metadata: LPLinkMetadata

    func makeNSView(context: Context) -> LPLinkView {
        LPLinkView(metadata: metadata)
    }

    func updateNSView(_ nsView: LPLinkView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LPLinkView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        let hasMedia = metadata.imageProvider != nil || metadata.videoProvider != nil
        return CGSize(width: width, height: hasMedia ? min(260, width * 0.60 + 32) : 62)
    }
}

/// The popover is a separate WindowServer window, including when its anchor is an accessory panel.
struct PiriReplySourcePopoverAnchor: NSViewRepresentable {
    var onWindowChange: (NSWindow?) -> Void = { _ in }
    let close: () -> Void

    func makeNSView(context: Context) -> PiriReplySourcePopoverWindow {
        let view = PiriReplySourcePopoverWindow()
        view.onWindowChange = onWindowChange
        view.close = close
        return view
    }

    func updateNSView(_ nsView: PiriReplySourcePopoverWindow, context: Context) {
        nsView.onWindowChange = onWindowChange
        nsView.close = close
    }
}

final class PiriReplySourcePopoverWindow: NSView {
    var onWindowChange: (NSWindow?) -> Void = { _ in }
    var close: () -> Void = {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { PiriReplySourceStrip.popovers.add(self) }
        else { PiriReplySourceStrip.popovers.remove(self) }
        onWindowChange(window)
    }
}

struct PiriReplyLinkCards: View {
    let entries: [PiriReplyLinks.Entry]
    var pasteboard: NSPasteboard = .general
    var onOpen: () -> Void = {}
    var onCopy: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                PiriReplyLinkRow(entry: entry, pasteboard: pasteboard, onOpen: onOpen, onCopy: onCopy)
            }
        }
    }
}

private struct PiriReplyLinkRow: View {
    let entry: PiriReplyLinks.Entry
    let pasteboard: NSPasteboard
    let onOpen: () -> Void
    let onCopy: () -> Void
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            link
            PiriReplyCopyButton(text: entry.url.absoluteString, label: "复制链接", pasteboard: pasteboard) { succeeded in
                if succeeded { onCopy() }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
        .piriReplyInset(cornerRadius: 15)
    }

    private var link: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return Link(destination: entry.url) {
            HStack(spacing: 9) {
                CuetIconTile(symbol: entry.symbol, size: 31, iconSize: 13.5, cornerRadius: 9, active: hovering)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(CuetFont.sans(12.5, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                    if let detail = entry.detail {
                        Text(detail)
                            .font(CuetFont.sans(10.5))
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovering ? palette.ink : palette.inkMuted)
                    .offset(x: hovering && !reduceMotion ? 1.5 : 0, y: hovering && !reduceMotion ? -1.5 : 0)
                    .frame(width: 16)
                    .accessibilityHidden(true)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.97))
        .simultaneousGesture(TapGesture().onEnded { onOpen() })
        .onHover { over in
            withAnimation(reduceMotion ? nil : CuetMotion.out(duration: 0.22)) {
                hovering = over
            }
        }
        .help(entry.url.absoluteString)
        .accessibilityLabel(entry.title)
        .accessibilityValue(entry.detail ?? "")
        .accessibilityHint("打开链接")
        .contextMenu {
            Button("复制链接") {
                pasteboard.clearContents()
                if pasteboard.setString(entry.url.absoluteString, forType: .string) { onCopy() }
            }
        }
    }
}
