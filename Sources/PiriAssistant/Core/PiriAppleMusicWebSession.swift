import AppKit
import OSLog
import WebKit

/// A private Apple Music browser profile. Apple hosts the player and all account UI.
@MainActor
final class PiriAppleMusicWebSession: NSObject {
    private static let log = Logger(subsystem: "local.piri.assistant", category: "AppleMusicWeb")

    enum Command {
        case capabilities, snapshot
        case playSong(String), playCatalog(id: String, type: String)
        case prepareJapaneseQueue([String]), playJapaneseQueue([String])
        case play, pause, stop, next, previous
        case seek(Double), volume(Double), shuffle(Bool), repeatMode(Int)
        case catalog(PiriAppleMusicWebCatalog.Command)

        var startsMedia: Bool {
            switch self {
            case .playSong, .playCatalog, .playJapaneseQueue, .play: true
            default: false
            }
        }

        fileprivate func controlArguments() throws -> [String: Any] {
            switch self {
            case .capabilities: ["action": "capabilities"]
            case .snapshot: ["action": "snapshot"]
            case .playSong(let id): try Self.playArguments(id: id, type: "song")
            case .playCatalog(let id, let type): try Self.playArguments(id: id, type: type)
            case .prepareJapaneseQueue(let ids): try Self.queueArguments("prepareJapaneseQueue", ids)
            case .playJapaneseQueue(let ids): try Self.queueArguments("playJapaneseQueue", ids)
            case .play: ["action": "play"]
            case .pause: ["action": "pause"]
            case .stop: ["action": "stop"]
            case .next: ["action": "next"]
            case .previous: ["action": "previous"]
            case .seek(let seconds): try Self.numericArguments("seek", seconds, range: 0...86_400)
            case .volume(let volume): try Self.numericArguments("volume", volume, range: 0...1)
            case .shuffle(let enabled): ["action": "shuffle", "value": enabled ? 1 : 0]
            case .repeatMode(let mode): try Self.numericArguments("repeatMode", Double(mode), range: 0...2)
            case .catalog: throw Failure.invalidRequest
            }
        }

        private static func playArguments(id: String, type: String) throws -> [String: Any] {
            let characters = Set("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ._-")
            guard ["song", "album", "playlist"].contains(type), (1...128).contains(id.utf8.count),
                  id.allSatisfy(characters.contains) else { throw Failure.invalidRequest }
            return ["action": "playCatalog", "type": type, "id": id]
        }

        private static func numericArguments(_ action: String, _ value: Double,
                                             range: ClosedRange<Double>) throws -> [String: Any] {
            guard value.isFinite, range.contains(value) else { throw Failure.invalidRequest }
            return ["action": action, "value": value]
        }

        private static func queueArguments(_ action: String, _ ids: [String]) throws -> [String: Any] {
            guard (1...5).contains(ids.count), Set(ids).count == ids.count, ids.allSatisfy({
                (1...20).contains($0.utf8.count) && $0.utf8.allSatisfy { (48...57).contains($0) }
            }) else { throw Failure.invalidRequest }
            return ["action": action, "ids": ids]
        }
    }

    enum Failure: String, LocalizedError {
        case signInRequired, unavailable, didNotStart, timeout, invalidRequest, unsupported, emptyQueue
        case notEntitled, itemUnavailable, rateLimited, queueRejected, controlUnconfirmed

        var logName: String { rawValue }

        var errorDescription: String? {
            switch self {
            case .signInRequired: "请先登录 Apple Music 网页播放器。"
            case .unavailable: "Apple Music 网页播放器暂时无法连接。"
            case .didNotStart: "Apple Music 网页播放器未能开始播放。"
            case .timeout: "Apple Music 网页播放器响应超时。"
            case .invalidRequest: "Apple Music 网页播放器无法处理此请求。"
            case .unsupported: "Apple Music 网页播放器暂未提供此控制。"
            case .emptyQueue: "Apple Music 暂无可继续播放的曲目。"
            case .notEntitled: "Apple Music 拒绝了此请求，请确认订阅和账号所在地区。"
            case .itemUnavailable: "此曲目或歌单在当前 Apple Music 地区不可用。"
            case .rateLimited: "Apple Music 请求过于频繁，请稍后重试。"
            case .queueRejected: "Apple Music 未能加入这项内容到播放队列。"
            case .controlUnconfirmed: "Apple Music 未能确认这项播放操作。"
            }
        }
    }

    static let shared = PiriAppleMusicWebSession()

    enum SignInRegion: Int {
        case system, mainlandChina
    }

    private static let musicHost = "music.apple.com"
    private static let signInRegionKey = "AppleMusicSignInRegion"
    private static let previouslyAuthorizedKey = "AppleMusicWebWasAuthorized"
    private static let accountHosts: Set<String> = [
        "appleid.apple.com", "idmsa.apple.com", "account.apple.com", "auth.apple.com", "signin.apple.com"
    ]
    // The fixed identifier keeps only this player’s Apple login across app launches.
    private lazy var dataStore = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "1BD8DD28-CA04-42E6-AE68-4792FD685013")!)
    private lazy var mainView = makeMainView()
    private lazy var mainWindow = makeWindow(for: mainView, isMain: true)
    private var popups: [ObjectIdentifier: NSWindow] = [:]
    private var mainNavigationFailed = false
    private var mainNavigationIsProvisional = false
    private var readyPage: URL?
    private var signInRegion = SignInRegion(rawValue: UserDefaults.standard.integer(forKey: signInRegionKey)) ?? .system
    private(set) var catalogGeneration = 0

    var wasPreviouslyAuthorized: Bool { UserDefaults.standard.bool(forKey: Self.previouslyAuthorizedKey) }

    func noteAuthorization() {
        if !wasPreviouslyAuthorized { UserDefaults.standard.set(true, forKey: Self.previouslyAuthorizedKey) }
    }

    func noteSignOut() {
        if wasPreviouslyAuthorized { UserDefaults.standard.removeObject(forKey: Self.previouslyAuthorizedKey) }
        catalogGeneration &+= 1
    }

    func showSignIn() {
        // The visible player can switch Apple accounts without leaving the origin.
        catalogGeneration &+= 1
        loadIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        mainWindow.makeKeyAndOrderFront(nil)
        mainWindow.makeFirstResponder(mainView)
        restoreRegionalSignInIfNeeded()
    }

    func execute(_ command: Command, onMediaStart: (@MainActor () -> Void)? = nil,
                 valid: @escaping @MainActor () -> Bool = { true }) async throws -> Data {
        try check(valid)
        let script: String
        let arguments: [String: Any]
        let commandError: Failure
        let stage: String
        if case .catalog(let catalogCommand) = command {
            script = PiriAppleMusicWebCatalog.Command.script
            arguments = catalogCommand.arguments
            commandError = .unavailable
            stage = catalogCommand.stage
        } else {
            script = Self.controls
            arguments = try command.controlArguments()
            commandError = .didNotStart
            stage = arguments["action"] as? String ?? "control"
        }
        do {
            try await waitForPlayer(valid: valid)
        } catch let failure as Failure {
            Self.log.error("Apple Music page readiness failed for \(stage, privacy: .public): \(failure.logName, privacy: .public)")
            throw failure
        }
        try check(valid)
        let source = """
        if (location.origin !== 'https://music.apple.com') return { error: 'origin' };
        const music = globalThis.MusicKit?.getInstance?.();
        if (!music) return { error: 'origin' };
        const signal = { expired: false };
        let timeoutID;
        try {
            return await Promise.race([
                (async () => { \(script) })(),
                new Promise(resolve => { timeoutID = setTimeout(() => {
                    signal.expired = true;
                    resolve({ error: 'timeout' });
                }, 9000); })
            ]);
        } catch (error) {
            const status = Number(error?.httpStatus ?? error?.status ?? error?.response?.status ?? error?.errors?.[0]?.status);
            if (status === 401) return { error: 'sign-in' };
            if (status === 403) return { error: 'entitlement' };
            if (status === 404) return { error: 'item-unavailable' };
            if (status === 429) return { error: 'rate-limited' };
            if (error?.name === 'TypeError' && !navigator.onLine) return { error: 'offline' };
            return { error: 'command' };
        } finally {
            clearTimeout(timeoutID);
        }
        """
        let monitor = onMediaStart.map { monitorMediaStart(valid: valid, started: $0) }
        defer { monitor?.cancel() }
        let output: Any?
        do {
            output = try await mainView.callAsyncJavaScript(source, arguments: arguments, in: nil, contentWorld: .page)
        } catch {
            try check(valid)
            let code = (error as NSError).code
            Self.log.error("Apple Music web bridge failed at \(stage, privacy: .public), code=\(code, privacy: .public)")
            throw Failure.unavailable
        }
        try check(valid)
        guard Self.isMusic(mainView.url) else { throw Failure.unavailable }
        if let response = output as? [String: String], let error = response["error"] {
            let failure: Failure
            switch error {
            case "sign-in": failure = .signInRequired
            case "timeout": failure = .timeout
            case "unsupported": failure = .unsupported
            case "empty-queue": failure = .emptyQueue
            case "entitlement": failure = .notEntitled
            case "item-unavailable": failure = .itemUnavailable
            case "rate-limited": failure = .rateLimited
            case "queue": failure = .queueRejected
            case "command": failure = commandError
            default: failure = .unavailable
            }
            if failure == .signInRequired { noteSignOut() }
            Self.log.error("Apple Music web stage \(stage, privacy: .public) failed: \(failure.logName, privacy: .public)")
            throw failure
        }
        guard let json = output as? String, let data = json.data(using: .utf8), data.count <= 256 * 1024 else {
            throw Failure.unavailable
        }
        if ["playCatalog", "prepareJapaneseQueue", "playJapaneseQueue", "play", "next", "previous"].contains(stage),
           let timing = try? JSONDecoder().decode(BridgeTiming.self, from: data) {
            Self.log.info("Apple Music web \(stage, privacy: .public): queueMs=\(timing.queueMilliseconds ?? 0, privacy: .public), playMs=\(timing.playMilliseconds ?? 0, privacy: .public), reusedQueue=\(timing.reusedQueue ?? false, privacy: .public)")
        }
        return data
    }

    /// Watch only this web player while a foreground playback request is pending.
    private func monitorMediaStart(valid: @escaping @MainActor () -> Bool,
                                   started: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled, valid(), let self {
                if await self.mainView.requestMediaPlaybackState() == .playing,
                   (try? await self.mainView.evaluateJavaScript(Self.musicPlayingProbe)) as? Bool == true {
                    if !Task.isCancelled, valid() {
                        Self.log.info("Apple Music WebKit reported media playback")
                        started()
                    }
                    return
                }
                do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
            }
        }
    }

    private static let musicPlayingProbe = #"""
    (() => {
        if (location.origin !== 'https://music.apple.com') return false;
        const music = globalThis.MusicKit?.getInstance?.();
        if (music?.isAuthorized !== true || !(music.nowPlayingItem ?? music.player?.nowPlayingItem)) return false;
        const state = music.playbackState ?? music.player?.playbackState;
        const playing = globalThis.MusicKit.PlaybackStates?.playing;
        return (music.isPlaying ?? music.player?.isPlaying) === true || state === 'playing'
            || (playing != null && state === playing);
    })()
    """#

    private struct BridgeTiming: Decodable {
        let queueMilliseconds: Int?
        let playMilliseconds: Int?
        let reusedQueue: Bool?
    }

    private func check(_ valid: () -> Bool) throws {
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
    }

    private func loadIfNeeded() {
        _ = mainWindow
        if !mainView.isLoading, mainView.url == nil || mainNavigationFailed {
            loadSignInPage(Self.signInURL(for: signInRegion))
        }
    }

    static func signInURL(for region: SignInRegion, systemRegion: String? = Locale.current.region?.identifier) -> URL {
        let code = region == .mainlandChina ? "cn" : systemRegion?.lowercased() ?? ""
        var url = URLComponents()
        url.scheme = "https"
        url.host = musicHost
        if code.utf8.count == 2, code.utf8.allSatisfy({ (97...122).contains($0) }) {
            url.path = "/\(code)/new"
        } else {
            url.path = "/"
        }
        return url.url!
    }

    private func loadSignInPage(_ url: URL) {
        readyPage = nil
        mainNavigationFailed = false
        mainNavigationIsProvisional = true
        mainView.load(URLRequest(url: url, timeoutInterval: 12))
    }

    private func restoreRegionalSignInIfNeeded() {
        let preferred = Self.signInURL(for: signInRegion)
        guard !mainView.isLoading, popups.isEmpty,
              let source = mainView.url, Self.isMusic(source),
              let preferredRegion = preferred.path.split(separator: "/").first,
              source.path.split(separator: "/").first != preferredRegion else { return }

        Task { [weak self] in
            guard let self,
                  let signedOut = try? await mainView.evaluateJavaScript(Self.signedOutProbe) as? Bool,
                  signedOut, mainView.url == source, !mainView.isLoading, popups.isEmpty, mainWindow.isVisible,
                  Self.signInURL(for: signInRegion) == preferred else { return }
            loadSignInPage(preferred)
        }
    }

    private func waitForPlayer(valid: @escaping @MainActor () -> Bool) async throws {
        loadIfNeeded()
        let deadline = ContinuousClock.now + .seconds(12)
        let start = ContinuousClock.now
        while ContinuousClock.now < deadline {
            try check(valid)
            if mainNavigationFailed { throw Failure.unavailable }
            if Self.isAccount(mainView.url) { throw Failure.signInRequired }
            if let page = mainView.url, Self.isMusic(page), !mainNavigationIsProvisional {
                if readyPage == page { return }
                let ready = try? await mainView.evaluateJavaScript(Self.readinessProbe)
                try check(valid)
                if ready as? Bool == true, mainView.url == page, !mainNavigationIsProvisional {
                    readyPage = page
                    let milliseconds = start.duration(to: .now).components
                    let elapsed = milliseconds.seconds * 1_000 + milliseconds.attoseconds / 1_000_000_000_000_000
                    Self.log.info("Apple Music web player is ready in \(elapsed, privacy: .public) ms")
                    return
                }
            }
            try await Task.sleep(for: .milliseconds(180))
        }
        throw Failure.timeout
    }

    private func makeMainView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .init(x: 0, y: 0, width: 980, height: 680), configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        return webView
    }

    private func makeWindow(for webView: WKWebView, isMain: Bool) -> NSWindow {
        let window = NSWindow(contentRect: webView.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = isMain ? "Apple Music · music.apple.com" : "Apple 账户 · apple.com"
        window.contentView = webView
        if isMain { addRegionPicker(to: window) }
        window.delegate = self
        window.center()
        return window
    }

    private func addRegionPicker(to window: NSWindow) {
        let picker = NSPopUpButton(frame: .zero, pullsDown: false)
        picker.controlSize = .small
        picker.bezelStyle = .inline
        picker.addItems(withTitles: ["系统地区", "中国大陆"])
        picker.selectItem(at: signInRegion.rawValue)
        picker.target = self
        picker.action = #selector(selectSignInRegion(_:))
        picker.toolTip = "Apple Music 地区"
        picker.setAccessibilityLabel("Apple Music 地区")
        picker.sizeToFit()

        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        accessory.view = NSView(frame: NSRect(x: 0, y: 0, width: picker.frame.width + 16, height: picker.frame.height))
        picker.frame.origin.x = 5
        accessory.view.addSubview(picker)
        window.addTitlebarAccessoryViewController(accessory)
    }

    @objc private func selectSignInRegion(_ picker: NSPopUpButton) {
        guard let region = SignInRegion(rawValue: picker.indexOfSelectedItem) else { return }
        signInRegion = region
        UserDefaults.standard.set(region.rawValue, forKey: Self.signInRegionKey)
        let url = Self.signInURL(for: region)
        if let current = mainView.url, Self.isMusic(current),
           current.path.split(separator: "/").first == url.path.split(separator: "/").first { return }
        loadSignInPage(url)
    }

    private static func isMusic(_ url: URL?) -> Bool {
        isSecure(url) && url?.host?.lowercased() == musicHost
    }

    private static func isAccount(_ url: URL?) -> Bool {
        guard isSecure(url), let host = url?.host?.lowercased() else { return false }
        return accountHosts.contains(host)
    }

    private static func isSecure(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme?.lowercased() == "https" && (url.port == nil || url.port == 443)
            && url.user == nil && url.password == nil
    }

    private static let readinessProbe = #"""
    (() => {
        if (location.origin !== 'https://music.apple.com') return false;
        try { return typeof globalThis.MusicKit?.getInstance?.()?.setQueue === 'function'; }
        catch { return false; }
    })()
    """#

    private static let signedOutProbe = #"""
    (() => {
        if (location.origin !== 'https://music.apple.com') return false;
        try { return globalThis.MusicKit?.getInstance?.()?.isAuthorized === false; }
        catch { return false; }
    })()
    """#

    private static let controls = #"""
    const permissions = () => ({
        authorized: music.isAuthorized === true,
        storefront: typeof music.storefrontId === 'string' ? music.storefrontId : null,
        playbackSupported: typeof music.play === 'function' && typeof music.setQueue === 'function'
    });
    const idOf = item => {
        const id = item?.attributes?.playParams?.catalogId ?? item?.attributes?.playParams?.id
            ?? item?.playParams?.catalogId ?? item?.playParams?.id ?? item?.id;
        return typeof id === 'string' || Number.isSafeInteger(id) ? String(id) : null;
    };
    const snapshot = () => {
        const player = music.player;
        const item = music.nowPlayingItem ?? player?.nowPlayingItem;
        const attributes = item?.attributes;
        const playback = globalThis.MusicKit.PlaybackStates;
        const state = music.playbackState ?? player?.playbackState;
        const playing = (music.isPlaying ?? player?.isPlaying) === true
            || state === 'playing' || (playback?.playing != null && state === playback.playing);
        const paused = state === 'paused' || (playback?.paused != null && state === playback.paused);
        const volume = music.volume ?? player?.volume;
        const repeat = music.repeatMode ?? player?.repeatMode;
        const shuffle = music.shuffleMode ?? player?.shuffleMode;
        const trackID = idOf(item);
        const artwork = attributes?.artwork?.url ?? item?.artwork?.url;
        const itemLink = attributes?.url ?? item?.url;
        const store = music.storefrontId;
        const trackLink = typeof store === 'string' && /^[a-z]{2}$/i.test(store) && /^\d{1,19}$/.test(trackID ?? '')
            ? 'https://music.apple.com/' + store.toLowerCase() + '/song/' + trackID : null;
        return {
            status: playing ? 'playing' : paused ? 'paused' : 'stopped',
            trackID,
            title: attributes?.name ?? item?.title ?? null,
            artist: attributes?.artistName ?? item?.artistName ?? null,
            album: attributes?.albumName ?? item?.albumName ?? null,
            position: music.currentPlaybackTime ?? player?.currentPlaybackTime ?? null,
            duration: music.currentPlaybackDuration ?? player?.currentPlaybackDuration ?? null,
            volume: Number.isFinite(volume) ? Math.round(volume * 100) : null,
            shuffle: Number.isInteger(shuffle) ? shuffle === 1 : null,
            repeatMode: ['off', 'one', 'all'][repeat] ?? null,
            artwork: typeof artwork === 'string' ? artwork : null,
            itemLink: typeof itemLink === 'string' ? itemLink : trackLink
        };
    };
    if (action === 'capabilities') return JSON.stringify(permissions());
    if (!permissions().authorized) return { error: 'sign-in' };
    const invoke = async (name, ...parameters) => {
        const target = typeof music[name] === 'function' ? music : music.player;
        if (typeof target?.[name] !== 'function') return false;
        await target[name](...parameters);
        return true;
    };
    const change = (name, newValue) => {
        const target = name in music ? music : music.player;
        if (!target || !(name in target)) return false;
        target[name] = newValue;
        return true;
    };
    const timestamp = () => performance.now();
    const timing = {};
    const measure = async (name, body) => {
        const start = timestamp();
        try { return await body(); }
        finally { timing[name] = Math.round(timestamp() - start); }
    };
    const setQueue = async descriptor => {
        try {
            await measure('queueMilliseconds', () => music.setQueue(descriptor));
            return true;
        } catch (error) {
            if (error?.httpStatus || error?.status || error?.response?.status || error?.errors?.[0]?.status) throw error;
            return false;
        }
    };
    const queueItems = () => (music.queue ?? music.player?.queue)?.items;
    const sameQueue = expected => {
        const actual = queueItems();
        return Array.isArray(actual) && actual.length === expected.length
            && expected.every((songID, index) => idOf(actual[index]) === songID);
    };
    const playPrepared = () => measure('playMilliseconds', () => music.play());
    let supported = true;
    switch (action) {
        case 'snapshot': break;
        case 'playCatalog':
            if (!await setQueue({[type]: id})) return {error: 'queue'};
            delete globalThis.__piriJapaneseQueue;
            if (signal.expired) return {error: 'timeout'};
            await playPrepared();
            if (signal.expired) {
                if (snapshot().trackID === id) await invoke('stop');
                return {error: 'timeout'};
            }
            break;
        case 'prepareJapaneseQueue': {
            const queue = music.queue ?? music.player?.queue;
            const current = snapshot();
            if (current.status === 'playing' || current.trackID || queue?.isEmpty === false || queue?.items?.length) {
                return JSON.stringify({...current, standbyPrepared: false});
            }
            if (!await setQueue({songs: ids, startPlaying: false})) return {error: 'queue'};
            // A background preparation must never start sound, even if a player version ignores the option.
            if (snapshot().status === 'playing') {
                await invoke('pause');
                return JSON.stringify({...snapshot(), ...timing, standbyPrepared: false});
            }
            const standbyPrepared = !signal.expired && sameQueue(ids);
            if (standbyPrepared) globalThis.__piriJapaneseQueue = {ids, standby: true};
            return JSON.stringify({...snapshot(), ...timing, standbyPrepared});
        }
        case 'playJapaneseQueue': {
            const before = snapshot();
            const cached = globalThis.__piriJapaneseQueue;
            if (cached && sameQueue(cached.ids) && cached.ids.length === ids.length &&
                cached.ids.every(songID => ids.includes(songID))) {
                timing.reusedQueue = true;
                if (cached.standby) {
                    cached.standby = false;
                    await playPrepared();
                    break;
                }
                const position = cached.ids.indexOf(before.trackID);
                if (before.status === 'playing' && position >= 0 && position + 1 < cached.ids.length) {
                    supported = await measure('playMilliseconds', () => invoke('skipToNextItem'));
                    break;
                }
            }
            const beforeIndex = ids.indexOf(before.trackID);
            const ordered = before.status === 'playing' && beforeIndex >= 0
                ? ids.slice(beforeIndex + 1).concat(ids.slice(0, beforeIndex + 1)) : ids;
            if (before.status === 'playing' && ordered[0] === before.trackID) return {error: 'empty-queue'};
            if (!await setQueue({songs: ordered, startPlaying: false})) return {error: 'queue'};
            if (signal.expired) return {error: 'timeout'};
            globalThis.__piriJapaneseQueue = {ids: ordered, standby: false};
            await playPrepared();
            if (signal.expired && ordered.includes(snapshot().trackID)) await invoke('stop');
            break;
        }
        case 'play':
            const queue = music.queue ?? music.player?.queue;
            if (globalThis.__piriJapaneseQueue?.standby && sameQueue(globalThis.__piriJapaneseQueue.ids)) {
                return {error: 'empty-queue'};
            }
            if (!snapshot().trackID && queue?.isEmpty !== false && !queue?.items?.length) {
                return {error: 'empty-queue'};
            }
            supported = await measure('playMilliseconds', () => invoke('play'));
            break;
        case 'pause': supported = await invoke('pause'); break;
        case 'stop': supported = await invoke('stop'); break;
        case 'next': supported = await measure('playMilliseconds', () => invoke('skipToNextItem')); break;
        case 'previous': supported = await measure('playMilliseconds', () => invoke('skipToPreviousItem')); break;
        case 'seek': supported = await invoke('seekToTime', value); break;
        case 'volume': supported = change('volume', value); break;
        case 'shuffle': supported = change('shuffleMode', value); break;
        case 'repeatMode': supported = change('repeatMode', value); break;
        default: supported = false;
    }
    return supported ? JSON.stringify({...snapshot(), ...timing}) : {error: 'unsupported'};
    """#
}

extension PiriAppleMusicWebSession: WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if webView === mainView {
            readyPage = nil
            catalogGeneration &+= 1
            mainNavigationIsProvisional = true
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === mainView { mainNavigationIsProvisional = false }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let frame = action.targetFrame else { return .allow }
        guard frame.isMainFrame else { return .allow }
        let url = action.request.url
        if Self.isMusic(url) { return .allow }
        if Self.isAccount(url), mainWindow.isVisible { return .allow }
        if webView !== mainView, url?.absoluteString == "about:blank" { return .allow }
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return .allow }
        let url = response.response.url
        if Self.isMusic(url) || (Self.isAccount(url) && mainWindow.isVisible) { return .allow }
        if webView !== mainView, url?.absoluteString == "about:blank" { return .allow }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let error = error as NSError
        guard webView === mainView else { return }
        mainNavigationIsProvisional = false
        guard error.domain != NSURLErrorDomain || error.code != NSURLErrorCancelled else { return }
        mainNavigationFailed = true
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === mainView {
            readyPage = nil
            catalogGeneration &+= 1
            mainNavigationIsProvisional = false
            mainNavigationFailed = true
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let url = action.request.url
        guard mainWindow.isVisible, action.targetFrame == nil,
              Self.isAccount(url) || Self.isMusic(url) || url == nil || url?.absoluteString == "about:blank" else { return nil }
        let popup = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 580), configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        let window = makeWindow(for: popup, isMain: false)
        popups[ObjectIdentifier(popup)] = window
        window.makeKeyAndOrderFront(nil)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        popups.removeValue(forKey: ObjectIdentifier(webView))?.close()
        if mainWindow.isVisible { mainWindow.makeKeyAndOrderFront(nil) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === mainWindow else { return true }
        sender.orderOut(nil)
        for popup in Array(popups.values) { popup.close() }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let popup = window.contentView as? WKWebView else { return }
        popups.removeValue(forKey: ObjectIdentifier(popup))
    }
}
