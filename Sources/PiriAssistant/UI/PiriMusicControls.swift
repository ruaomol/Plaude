import AppKit
import SwiftUI

/// Controls the same player that supplied the verified track and progress.
struct PiriMusicControls: View {
    @ObservedObject var music: PiriAppleMusic
    var onControlTap: () -> Void = {}

    var body: some View {
        PiriMusicCard(state: music.state, action: music.lastConfirmedAction, isBusy: music.isBusy,
                      message: music.controlMessage, onControl: { action in
            onControlTap()
            Task { await music.control(action) }
        }, onSeek: { position in
            Task { await music.seek(to: position) }
        }, onOpenApp: onControlTap)
        .task {
            while !Task.isCancelled {
                await music.refresh()
                do { try await Task.sleep(for: .milliseconds(2200)) } catch { return }
            }
        }
    }
}

struct PiriMusicCard: View {
    let state: PiriAppleMusicNowPlaying?
    let action: PiriAppleMusic.ConfirmedAction?
    let isBusy: Bool
    let message: String?
    let onControl: (String) -> Void
    let onSeek: (Double) -> Void
    var onOpenApp: () -> Void = {}

    @CuetReducedMotion private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var scrubPosition: Double? = nil
    @ViewState private var isScrubbing = false

    private var trackTitle: String? { nonempty(state?.title) }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            track
            CuetCardRows {
                if let state, let position = state.position, position.isFinite,
                   let duration = state.duration, duration.isFinite, duration > 0 {
                    timeline(position: position, duration: duration)
                        .transition(.opacity)
                }
                transport
                    .frame(maxWidth: .infinity)
            }
            if let message = nonempty(message) {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(CuetFont.sans(11))
                    .foregroundStyle(palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset(cornerRadius: 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Apple Music")
        .accessibilityValue(playbackLabel)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.34), value: state?.trackID)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.30), value: state?.isPlaying)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.26), value: controlFeedback)
        .animation(reduceMotion ? nil : CuetMotion.hover, value: isBusy)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.28), value: message)
        .onChange(of: state?.trackID) { _, _ in
            isScrubbing = false
            scrubPosition = nil
        }
    }

    private var track: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return HStack(spacing: 10) {
            PiriMusicArtwork(url: state?.artworkURL, isPlaying: state?.isPlaying == true)
                .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(trackTitle ?? "暂无曲目")
                    .font(CuetFont.sans(14.5, weight: .semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                if let detail {
                    Text(detail)
                        .font(CuetFont.sans(11.5))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            if let feedback = controlFeedback {
                Image(systemName: feedback.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.clay)
                    .contentTransition(.symbolEffect(.replace))
                    .help(feedback.title)
                    .accessibilityLabel(feedback.title)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.78).combined(with: .opacity))
            }

            if let destination = state?.appleMusicURL {
                Link(destination: destination) {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 28, height: 28)
                        .background(palette.iconTile, in: Circle())
                        .overlay { Circle().strokeBorder(palette.hairline, lineWidth: 0.65) }
                        .contentShape(Circle())
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
                .simultaneousGesture(TapGesture().onEnded { onOpenApp() })
                .help("在 Apple Music 中打开")
                .accessibilityLabel("在 Apple Music 中打开")
            }
        }
    }

    private var controlFeedback: PiriAppleMusic.ConfirmedAction? {
        guard let action, ["volume", "shuffle", "repeat", "favorite"].contains(action.command) else { return nil }
        return action
    }

    private var transport: some View {
        HStack(spacing: 8) {
            transportButton("previous", icon: "backward.end.fill", title: "上一首", enabled: trackTitle != nil)
            if state?.isPlaying == true {
                transportButton("pause", icon: "pause.fill", title: "暂停", prominent: true)
            } else {
                transportButton(state?.status == .paused && trackTitle != nil ? "resume" : "play",
                                icon: "play.fill", title: "播放", prominent: true)
            }
            transportButton("next", icon: "forward.end.fill", title: "下一首", enabled: trackTitle != nil)
        }
    }

    private func transportButton(_ intent: String, icon: String, title: String,
                                 prominent: Bool = false, enabled: Bool = true) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return Button {
            onControl(intent)
        } label: {
            Group {
                if prominent && isBusy {
                    CuetSpinner(size: 13, lineWidth: 1.6, tint: palette.primaryPillInk)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: prominent ? 12.5 : 11, weight: .semibold))
                        .foregroundStyle(prominent ? palette.primaryPillInk : palette.inkSecondary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: prominent ? 38 : 30, height: prominent ? 32 : 30)
            .background {
                if prominent {
                    Capsule(style: .continuous)
                        .fill(palette.primaryPillFill)
                }
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
        .disabled(isBusy || !enabled)
        .opacity(enabled && (!isBusy || prominent) ? 1 : 0.36)
        .help(title)
        .accessibilityLabel(title)
    }

    private func timeline(position: Double, duration: Double) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let value = min(duration, max(0, scrubPosition ?? position))
        return HStack(spacing: 7) {
            Text(Self.stamp(value))
                .contentTransition(.numericText())
                .frame(minWidth: 25, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: Binding(get: { value }, set: { next in
                if isScrubbing { scrubPosition = next }
                else { seek(next, duration: duration) }
            }), in: 0...duration, onEditingChanged: { editing in
                isScrubbing = editing
                if !editing, let scrubPosition {
                    seek(scrubPosition, duration: duration)
                    self.scrubPosition = nil
                }
            })
            .controlSize(.mini)
            .tint(palette.clay)
            .disabled(isBusy || state?.status == .stopped || trackTitle == nil)
            .accessibilityLabel("播放进度")
            .accessibilityValue("\(Self.stamp(value)) / \(Self.stamp(duration))")
            Text(Self.stamp(duration))
                .fixedSize()
                .accessibilityHidden(true)
        }
        .font(CuetFont.sans(10).monospacedDigit())
        .foregroundStyle(palette.inkMuted)
    }

    private func seek(_ position: Double, duration: Double) {
        // Both transports reject a position at the end of an item.
        onSeek(min(max(0, position), max(0, duration - 1)))
    }

    private var playbackLabel: String {
        switch state?.status {
        case .playing: "正在播放"
        case .paused: "已暂停"
        case .stopped, nil: "当前无播放"
        }
    }

    private var detail: String? {
        nonempty(state?.artist) ?? nonempty(state?.album)
    }

    private func nonempty(_ value: String?) -> String? {
        guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func stamp(_ time: Double) -> String {
        let seconds = Int(exactly: time.rounded(.down)) ?? 0
        return String(format: "%lld:%02lld", Int64(seconds / 60), Int64(seconds % 60))
    }
}

private struct PiriMusicArtwork: View {
    let url: URL?
    var isPlaying: Bool = true
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var cover: (url: URL, image: NSImage)? = nil

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack {
            shape.fill(palette.iconTile)
            if let cover, cover.url == url {
                Image(nsImage: cover.image)
                    .resizable()
                    .scaledToFill()
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(palette.hairline, lineWidth: 0.7)
                .allowsHitTesting(false)
        }
        .scaleEffect(reduceMotion || isPlaying ? 1.0 : 0.95)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.34), value: isPlaying)
        .accessibilityHidden(true)
        .task(id: url) {
            cover = nil
            guard let url, let image = await Self.load(url), !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : CuetMotion.out(duration: 0.32)) { cover = (url, image) }
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 5
        configuration.urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024, diskCapacity: 0)
        return URLSession(configuration: configuration, delegate: ArtworkRedirects(), delegateQueue: nil)
    }()

    private static func load(_ url: URL) async -> NSImage? {
        guard PiriAppleMusicNowPlaying.isArtworkCDN(url),
              let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url.map(PiriAppleMusicNowPlaying.isArtworkCDN) == true,
              http.mimeType?.hasPrefix("image/") == true, data.count <= 750_000 else { return nil }
        return NSImage(data: data)
    }

    private final class ArtworkRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(request.url.map(PiriAppleMusicNowPlaying.isArtworkCDN) == true ? request : nil)
        }
    }
}
