import AppKit
import SwiftUI
import PiKit

/// Only this strip exposes the draft's recognized video links.
struct ComposerAttachmentStrip: View {
    let files: [Attachment]
    let draft: String
    let previews: VideoLinkPreviewStore
    var spacing: CGFloat = 12
    var insets = EdgeInsets(top: 12, leading: 12, bottom: 8, trailing: 12)
    var allowsVideoActions = true
    let removeFile: (Attachment) -> Void
    let removeVideo: (VideoLink) -> Void

    var body: some View {
        let links = VideoLink.inText(draft)
        if !files.isEmpty || !links.isEmpty {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(files) { item in
                        if let file = LocalArtifact(url: item.url) {
                            AttachmentTile(file: file) { removeFile(item) }
                        }
                    }
                    ForEach(links) { link in
                        ComposerVideoLinkTile(link: link, previews: previews) { removeVideo(link) }
                            .disabled(!allowsVideoActions)
                    }
                }.padding(insets)
            }.scrollIndicators(.hidden)
                .accessibilityIdentifier("composer-attachments")
        }
    }
}

private struct ComposerVideoLinkTile: View {
    let link: VideoLink
    @ObservedObject var previews: VideoLinkPreviewStore
    let remove: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced

    private var preview: VideoLinkPreview? { previews.preview(for: link) }
    private var provider: String {
        link.provider == .file ? link.url.host ?? link.provider.rawValue : link.provider.rawValue
    }

    var body: some View {
        let title = preview?.title ?? link.fallbackTitle
        ZStack(alignment: .topTrailing) {
            Link(destination: link.url) {
                HStack(spacing: 10) {
                    cover
                    VStack(alignment: .leading, spacing: 4) {
                        Text(provider).font(Theme.sans(10, weight: .medium))
                            .foregroundStyle(Theme.secondary).lineLimit(1)
                        Text(title).font(Theme.sans(12, weight: .medium))
                            .foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 25)
                }.frame(width: 226, height: 68, alignment: .leading)
                    .contentShape(RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(ReferenceButtonStyle(radius: 10))
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border, lineWidth: 0.65).allowsHitTesting(false))
                .accessibilityLabel(title)
                .accessibilityValue(provider)
                .accessibilityHint(InterfaceLanguage.text("打开链接", locale: locale.identifier))
                .accessibilityIdentifier("composer-video-link")
                .help(link.url.absoluteString)
            Button(action: remove) {
                CDSIcon(symbol: "X", size: 11).frame(width: 22, height: 22)
            }.buttonStyle(ReferenceButtonStyle(radius: 5))
                .foregroundStyle(Theme.secondary)
                .padding(3)
                .accessibilityIdentifier("composer-video-link-remove")
                .accessibilityLabel(InterfaceLanguage.text("移除视频链接", locale: locale.identifier))
                .accessibilityValue(title)
                .help(InterfaceLanguage.text("移除视频链接", locale: locale.identifier))
        }.task(id: link.id) { await previews.load(link) }
    }

    private var cover: some View {
        let image = preview?.thumbnail.flatMap(NSImage.init(data:))
        return ZStack {
            Theme.hover
            if let image {
                Image(nsImage: image).resizable().scaledToFill().transition(.opacity)
            }
            CDSIcon(symbol: "PlayFilled", size: 12).foregroundStyle(.white)
                .frame(width: 26, height: 26).background(.black.opacity(0.60), in: Circle())
        }.frame(width: 100, height: 68).clipped()
            .animation(reduced || systemReduced ? nil : AppMotion.state, value: image != nil)
            .accessibilityHidden(true)
    }
}

extension AppStore {
    func removeComposerVideoLink(_ link: VideoLink) {
        if removeVideoLink(link, from: draft, apply: applyComposerEdit) { composerFocusRevision += 1 }
    }

    func removeBotHomeVideoLink(_ link: VideoLink) -> Bool {
        guard removeVideoLink(link, from: botSetup.goal, apply: applyBotHomeComposerEdit) else { return false }
        botHomeFocusRevision += 1
        return true
    }

    private func removeVideoLink(_ link: VideoLink, from text: String, apply: (String, String, NSRange) -> Void) -> Bool {
        // Preserve the input method's pending composition if an accessibility
        // press reaches this button without first leaving the native editor.
        guard (NSApp?.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        var before = text
        for range in ComposerVideoDraft(text).removalRanges(for: link).reversed() {
            guard let index = Range(range, in: before) else { continue }
            let after = before.replacingCharacters(in: index, with: "")
            apply(before, after, range)
            before = after
        }
        return text != before
    }
}
