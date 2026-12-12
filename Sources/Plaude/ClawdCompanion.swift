import SwiftUI
import AppKit
import WebKit

enum ClawdRole: Equatable {
    case welcome, assistant, approval, thinking, building, typing, reading, happy, error, resting, dozing, sleeping, walking, entering, sweeping, carrying, dragging, shy, peeking, leaving, wizard, annoyed, hopping, sleepyArrival, callDialing, callListening, callSpeaking, callEnded
    var assetName: String {
        switch self {
        case .welcome: return "clawd-idle-look"
        case .assistant: return "clawd-idle-follow"
        case .approval: return "clawd-notification"
        case .thinking: return "clawd-working-thinking"
        case .building: return "clawd-working-building"
        case .typing: return "clawd-working-typing"
        case .reading: return "clawd-idle-reading"
        case .happy: return "clawd-happy"
        case .error: return "clawd-error"
        case .resting: return "clawd-idle-living"
        case .dozing: return "clawd-idle-doze"
        case .sleeping: return "clawd-sleeping"
        case .walking: return "clawd-mini-crabwalk"
        case .entering: return "clawd-mini-enter"
        case .sweeping: return "clawd-working-sweeping"
        case .carrying: return "clawd-working-carrying"
        case .dragging: return "clawd-react-drag"
        case .shy: return "clawd-aegyo-shy"
        case .peeking: return "clawd-mini-peek"
        case .leaving: return "clawd-mini-enter"
        case .wizard: return "clawd-working-wizard"
        case .annoyed: return "clawd-react-annoyed"
        case .hopping: return "clawd-react-double-jump"
        case .sleepyArrival: return "clawd-mini-enter-sleep"
        case .callDialing: return "clawd-call-dialing"
        case .callListening: return "clawd-call-listening"
        case .callSpeaking: return "clawd-call-speaking"
        case .callEnded: return "clawd-call-ended"
        }
    }
    var viewport: String {
        // Every upstream drawing uses the same torso origin and foot baseline.
        // A shared camera preserves body scale when hats, books or effects appear.
        "-10 -16 36 32"
    }
}

private func stripMismatchedViewBoxRules(_ svg: String, viewport: String) -> String {
    // CoreSVG (NSImage(data:)) ignores CSS attribute selectors like
    // svg[data-skin="yukino-uniform"][class^="call-"][viewBox="-3 3 22 15"]
    // and applies their declarations unconditionally, distorting hair/locks
    // when rendered at other viewBoxes. Strip rules targeting another viewBox.
    guard let regex = try? NSRegularExpression(
        pattern: #"svg(?:\[[^\]]*\])*\[viewBox="([^"]+)"\][^{]*\{[^}]*\}"#,
        options: [.dotMatchesLineSeparators]
    ) else { return svg }
    let full = NSRange(svg.startIndex..<svg.endIndex, in: svg)
    let matches = regex.matches(in: svg, range: full)
    guard !matches.isEmpty else { return svg }
    var cleaned = svg
    for match in matches.reversed() {
        guard let vbRange = Range(match.range(at: 1), in: cleaned),
              String(cleaned[vbRange]) != viewport,
              let range = Range(match.range, in: cleaned) else { continue }
        cleaned.removeSubrange(range)
    }
    return cleaned
}

private func croppedClawd(_ svg: String, viewport: String, forCoreSVG: Bool = false) -> String {
    // These SVGs were drawn as desktop pets. Their ground plane becomes an unwanted
    // underline when the character sits on a UI surface. Remove that plane in both
    // static and animated rendering, preserving feet, props and body shading.
    var result = ClawdArtworkSource.withoutGroundPlane(svg)
    if forCoreSVG { result = stripMismatchedViewBoxRules(result, viewport: viewport) }
    guard let tag = result.range(of: "<svg\\b[^>]*>", options: .regularExpression) else { return result }
    let camera=viewport.split(separator:" ").compactMap { Double($0) }
    let width=camera.count == 4 ? camera[2]*10:360
    let height=camera.count == 4 ? camera[3]*10:320
    let opening = String(result[tag]).replacingOccurrences(of: "viewBox=\"[^\"]*\"", with: "viewBox=\"\(viewport)\"", options: .regularExpression)
        .replacingOccurrences(of: "width=\"500\"", with: "width=\"\(width)\"")
        .replacingOccurrences(of: "height=\"500\"", with: "height=\"\(height)\"")
    result.replaceSubrange(tag, with: opening); return result
}

@MainActor enum ClawdCallPortrait {
    static let viewport = "-3 1 21 15"
    static let stageViewport = "-4 1 26 17"
    static let stageSize = CGSize(width: 156, height: 102)
    private static var portraits: [String: String] = [:]

    static func artwork(_ character: CompanionCallCharacter?) -> URL {
        let asset = "clawd-call-listening.svg"
        return character?.artwork(asset) ?? ClawdAssets.directory.appendingPathComponent(asset)
    }

    static func menuImage(_ character: CompanionCallCharacter?, skin: ClawdProviderSkin? = nil) -> String {
        let resolvedSkin = skin ?? ClawdProviderSkinState.shared.active
        let url = artwork(character)
        let effectiveSkin: ClawdProviderSkin = character == nil ? resolvedSkin : .plaude
        let key = "\(url.path)|\(effectiveSkin.rawValue)"
        if let portrait = portraits[key] { return portrait }
        guard let svg = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        let themed = ClawdArtworkSource.applyingProviderSkinIfBase(svg, url: url, skin: effectiveSkin)
        let cropped = croppedClawd(themed, viewport: viewport)
        let portrait = "data:image/svg+xml;base64," + Data(cropped.utf8).base64EncodedString()
        portraits[key] = portrait
        return portrait
    }
}

/// WebKit-rasterized crisp pixel-art snapshot cache so character portraits and
/// the call stage carousel render through the exact same SVG engine as live
/// `OriginalClawdSVG` (zero CoreSVG CSS/transform drift) while allowing silky
/// GPU-composited SwiftUI transforms.
@MainActor final class ClawdWebPortraitCache: NSObject, ObservableObject, WKNavigationDelegate {
    static let shared = ClawdWebPortraitCache()
    @Published private(set) var images: [String: NSImage] = [:]

    private struct Job {
        let key: String
        let url: URL
        let viewport: String
        let size: CGSize
        let skin: ClawdProviderSkin
    }

    private var queue: [Job] = []
    private var queuedKeys: Set<String> = []
    private var active: Job?
    private var webView: WKWebView?

    static func cacheKey(url: URL, viewport: String, size: CGSize, skin: ClawdProviderSkin = .plaude) -> String {
        let effectiveSkin: ClawdProviderSkin = url.path.contains("/ClawdSkins/") ? .plaude : skin
        return "\(url.path)|\(effectiveSkin.rawValue)|\(viewport)|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    func image(url: URL, viewport: String, size: CGSize, skin: ClawdProviderSkin? = nil) -> NSImage? {
        let resolvedSkin = skin ?? ClawdProviderSkinState.shared.active
        let effectiveSkin: ClawdProviderSkin = url.path.contains("/ClawdSkins/") ? .plaude : resolvedSkin
        let key = Self.cacheKey(url: url, viewport: viewport, size: size, skin: effectiveSkin)
        if let cached = images[key] { return cached }
        enqueue(Job(key: key, url: url, viewport: viewport, size: size, skin: effectiveSkin))
        return nil
    }

    func prewarmCallCharacters(skin: ClawdProviderSkin? = nil) {
        let resolvedSkin = skin ?? ClawdProviderSkinState.shared.active
        let roles: [CompanionCallCharacter?] = [nil]
        for role in roles {
            let url = ClawdCallPortrait.artwork(role)
            _ = image(url: url, viewport: ClawdCallPortrait.stageViewport, size: ClawdCallPortrait.stageSize, skin: resolvedSkin)
            _ = image(url: url, viewport: ClawdCallPortrait.viewport, size: CGSize(width: 24, height: 24), skin: resolvedSkin)
        }
    }

    private func enqueue(_ job: Job) {
        guard images[job.key] == nil, !queuedKeys.contains(job.key), active?.key != job.key else { return }
        queuedKeys.insert(job.key)
        queue.append(job)
        pump()
    }

    private func pump() {
        guard active == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        queuedKeys.remove(job.key)
        guard images[job.key] == nil,
              let data = try? Data(contentsOf: job.url),
              let rawSVG = String(data: data, encoding: .utf8) else {
            pump()
            return
        }
        active = job
        let themed = ClawdArtworkSource.applyingProviderSkinIfBase(rawSVG, url: job.url, skin: job.skin)
        let svg = croppedClawd(themed, viewport: job.viewport)
        let html = """
        <!doctype html><html><head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; script-src 'none'; frame-src 'none'; object-src 'none'; connect-src 'none'"><style>html,body{margin:0;width:100%;height:100%;overflow:hidden;background:transparent}body{display:flex;align-items:flex-end;justify-content:center}body>svg{width:100%;height:100%;image-rendering:pixelated}*,*::before,*::after{animation:none!important;transition:none!important}</style></head><body>\(svg)</body></html>
        """
        let view = ensureWebView(size: job.size)
        view.setFrameSize(job.size)
        view.loadHTMLString(html, baseURL: nil)
    }

    private func ensureWebView(size: CGSize) -> WKWebView {
        if let existing = webView { return existing }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = self
        webView = view
        return view
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let job = active else { return }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(origin: .zero, size: job.size)
        config.snapshotWidth = NSNumber(value: Double(job.size.width * 2))
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let image {
                    image.size = job.size
                    self.images[job.key] = image
                }
                self.active = nil
                self.pump()
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        active = nil
        pump()
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
}

struct ClawdWebPortraitImage: View {
    let url: URL
    let viewport: String
    let renderSize: CGSize
    @ObservedObject private var cache = ClawdWebPortraitCache.shared
    @ObservedObject private var skinState = ClawdProviderSkinState.shared

    var body: some View {
        let skin = skinState.active
        let key = ClawdWebPortraitCache.cacheKey(url: url, viewport: viewport, size: renderSize, skin: skin)
        if let image = cache.images[key] {
            Image(nsImage: image)
                .resizable()
                .interpolation(.none)
                .scaledToFit()
        } else {
            StaticClawdSVG(url: url, viewport: viewport)
                .onAppear { _ = cache.image(url: url, viewport: viewport, size: renderSize, skin: skin) }
                .onChange(of: skin) { _, newSkin in
                    _ = cache.image(url: url, viewport: viewport, size: renderSize, skin: newSkin)
                }
        }
    }
}

/// Local original artwork with a shared camera and stable character scale.
struct ClawdAvatar: View {
    @AppStorage("clawdAssetDirectory") private var assetDirectory = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.plaudeReduceMotion) private var appReduceMotion
    var role: ClawdRole = .assistant
    var width: CGFloat = 34
    var height: CGFloat = 28
    var onReady: (() -> Void)? = nil
    static var defaultDirectory: URL {
        ClawdAssets.directory
    }
    private var directory: URL { assetDirectory.isEmpty ? Self.defaultDirectory : URL(fileURLWithPath: assetDirectory, isDirectory: true) }
    private var asset: URL {
        directory.appendingPathComponent(role.assetName + ".svg")
    }
    private var viewport: String { role.viewport }
    var body: some View {
        Group {
            if FileManager.default.fileExists(atPath: asset.path) {
                if !reduceMotion && !appReduceMotion {
                    OriginalClawdSVG(url: asset, viewport: viewport, reduceMotion: false, reverse: role == .leaving, onReady: onReady)
                        .allowsHitTesting(false)
                } else {
                    StaticClawdSVG(url: asset, viewport: viewport)
                }
            } else { PlaudeMark(size: min(width, height)) }
        }.frame(width: width, height: height).accessibilityHidden(true)
    }
}

struct StaticClawdSVG: View {
    let url: URL
    let viewport: String
    var face:URL?=nil
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    private var image: NSImage? {
        ClawdImageCache.image(url: url, viewport: viewport, face: face, skin: skinState.active)
    }
    var body: some View {
        if let image { Image(nsImage: image).resizable().interpolation(.none).scaledToFit() }
    }
}

@MainActor private enum ClawdImageCache {
    static var images: [String: NSImage] = [:]
    static func image(url: URL, viewport: String, face: URL? = nil, skin: ClawdProviderSkin = .plaude) -> NSImage? {
        let effectiveSkin: ClawdProviderSkin = url.path.contains("/ClawdSkins/") ? .plaude : skin
        let key = url.path + "|" + effectiveSkin.rawValue + "|" + viewport + (face?.path ?? "")
        if let image = images[key] { return image }
        guard let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let faced = ClawdArtworkSource.withFace(source, face: face)
        let themed = ClawdArtworkSource.applyingProviderSkinIfBase(faced, url: url, skin: effectiveSkin)
        let cropped = croppedClawd(themed, viewport: viewport, forCoreSVG: true)
        guard let data = cropped.data(using: .utf8), let image = NSImage(data: data) else { return nil }
        images[key] = image
        return image
    }
}

struct OriginalClawdSVG: NSViewRepresentable {
    var url: URL
    var viewport: String
    var reduceMotion: Bool
    var reverse = false
    var onReady: (() -> Void)? = nil
    var face:URL?=nil
    var transitionDuration=0.08
    var expressive=false
    /// Local pose projection for a persistent SVG rig; changing it does not
    /// navigate WebKit, restart breathing, or crossfade two characters.
    var pose:String?=nil
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    func makeNSView(context: Context) -> ClawdSVGSurface { ClawdSVGSurface() }
    func updateNSView(_ view: ClawdSVGSurface, context: Context) {
        let effectiveSkin: ClawdProviderSkin = url.path.contains("/ClawdSkins/") ? .plaude : skinState.active
        let key = url.path + "|" + effectiveSkin.rawValue + "|" + viewport + (expressive ? ":expressive":face?.path ?? "") + (reduceMotion ? ":still" : "") + (reverse ? ":reverse" : "")
        view.expressive=expressive;view.face=face;view.reducedFace=reduceMotion;view.providerSkin=effectiveSkin
        view.pose=pose
        guard view.loaded != key else { if expressive { view.updateFace() };view.updatePose();return }
        guard let data = try? Data(contentsOf: url), let rawSVG = String(data: data, encoding: .utf8) else { return }
        let faced = expressive ? rawSVG : ClawdArtworkSource.withFace(rawSVG, face: face)
        let themed = ClawdArtworkSource.applyingProviderSkinIfBase(faced, url: url, skin: effectiveSkin)
        let svg = croppedClawd(themed, viewport: viewport)
        let motion = reduceMotion ? "*,*::before,*::after{animation-play-state:paused!important;transition:none!important}" : reverse ? "svg *{animation-direction:reverse!important}" : ""
        let html = """
        <!doctype html><html><head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; script-src 'none'; frame-src 'none'; object-src 'none'; connect-src 'none'"><style>html,body{margin:0;width:100%;height:100%;overflow:hidden;background:transparent}body{display:flex;align-items:flex-end;justify-content:center}body>svg{width:100%;height:100%;image-rendering:pixelated}\(motion)</style></head><body>\(svg)</body></html>
        """
        view.transitionDuration=transitionDuration
        view.load(html, key: key, placeholder: ClawdImageCache.image(url: url, viewport: viewport, face: face, skin: effectiveSkin), animated: !reduceMotion, ready: onReady)
    }
}

/// Keep the last rendered state on screen until its replacement is ready. Loading
/// a different SVG into one web view used to flash blank and restart hover states.
final class ClawdSVGSurface: NSView, WKNavigationDelegate {
    var loaded = ""
    var transitionDuration=0.08
    var expressive=false
    var pose:String?
    private var appliedPose:String?
    var face:URL?
    var reducedFace=false
    var providerSkin: ClawdProviderSkin = .plaude
    private var appliedFace=""
    private var heldFace=""
    private var faceBegan=0.0
    private(set) var loadCount=0
    private var current: WKWebView?
    private var pending: WKWebView?
    private var placeholder: NSImageView?
    private var animated = true
    private var ready: (() -> Void)?
    func load(_ html: String, key: String, placeholder image: NSImage?, animated: Bool, ready: (() -> Void)?) {
        loadCount += 1;appliedFace="";appliedPose=nil
        loaded = key; self.animated = animated
        self.ready = ready
        pending?.navigationDelegate = nil; pending?.stopLoading(); pending?.removeFromSuperview()
        if !animated, current == nil, placeholder == nil, let image {
            let still = NSImageView(frame: bounds); still.image = image; still.imageScaling = .scaleProportionallyUpOrDown
            still.autoresizingMask = [.width, .height]; addSubview(still); placeholder = still
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        // No network, embedded frames, plugins or scripts. Only local SVG and its original CSS motion.
        let view = WKWebView(frame: bounds, configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = self
        view.setAccessibilityElement(false)
        view.autoresizingMask = [.width, .height]; view.alphaValue = 0
        addSubview(view); pending = view
        view.loadHTMLString(html, baseURL: nil)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === pending else { return }
        let previous = current, still = placeholder
        current = webView; pending = nil; placeholder = nil
        if expressive { updateFace() }
        updatePose()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? transitionDuration : 0
            webView.animator().alphaValue = 1; previous?.animator().alphaValue = 0; still?.animator().alphaValue = 0
        } completionHandler: { [weak self] in previous?.removeFromSuperview(); still?.removeFromSuperview(); if self?.current === webView { self?.ready?() } }
    }
    func updateFace() {
        guard expressive,pending == nil,let current else { return }
        let key=(face?.path ?? "neutral") + "|" + providerSkin.rawValue
        guard appliedFace != key else { return };appliedFace=key
        let now=ProcessInfo.processInfo.systemUptime
        if heldFace != key { heldFace=key;faceBegan=now }
        guard let script=ClawdExpressionScript.make(face:face,reduced:reducedFace,elapsed:max(0,now-faceBegan),skin:providerSkin) else { return }
        current.evaluateJavaScript(script,completionHandler:nil)
    }
    func updatePose() {
        guard pending == nil,let current,let pose,
              (ClawdScreenMotion(rawValue:pose) != nil || ClawdCallActivityState(rawValue:pose) != nil || pose == "task-completed"),
              appliedPose != pose else { return }
        appliedPose=pose
        current.evaluateJavaScript("document.querySelector('svg[data-side-edge],svg[data-side-phone]')?.setAttribute('data-motion','\(pose)');void 0",completionHandler:nil)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
}

