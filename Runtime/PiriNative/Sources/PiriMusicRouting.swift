import Foundation

/// Explicit player choices take priority over the conversation's confirmed player and
/// the foreground music app. Apple Music remains the default when none applies.
enum PiriMusicRouting {
    private static let dailySection = #"每日(?:歌曲)?推荐(?:歌单|页(?:面)?)?|daily\s+(?:song\s+)?recommendations?"#
    private static let currentSurface = #"(?:当前|这个|这|正在打开的)(?:界面|窗口|页面|应用|播放器)"#
    private static let appQualifier = #"\s*(?:"# + currentSurface
        + #"\s*的\s*|桌面(?:上|端|客户端|版)?(?:的)?\s*|客户端\s*|mac\s*上的\s*|the\s+)*"#
    private static let namedTrackAction = #"(?:播放|播|来|放|听|点(?:播)?|换)\s*(?:一首|一曲|首)\s*"#
    private static let selectionLead = #"^(?:(?:请|麻烦|帮我|给我|我想|现在|please\b)\s*)*"#
    private static let providerPattern = Player.allCases.flatMap(\.names).sorted { $0.count > $1.count }
        .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    private static let selectionScope = #"(?:(?:(?:在|用|从|到)\s*)?(?:"# + appQualifier + "(?:" + providerPattern + ")|" + currentSurface
        + #")\s*(?:桌面(?:客户端|端|版)|客户端)?\s*(?:的?"# + dailySection
        + #")?(?:里面|里边|当中|里|中|上)?\s*)?"#
    private static let unspecifiedSong = #"(?:(?:随便|好听的|一首)?(?:中文|国语|华语|粤语|日语|日文|英文|英语)?(?:歌曲|歌|音乐)|中文的|日语的|英文的)"#
    private static let sameArtistSong = #"(?:他|她|它|他们|她们|它们|这个(?:歌手|乐队)|同一(?:位歌手|个乐队))的(?:歌(?:曲)?|曲子)"#

    enum Player: String, CaseIterable {
        case apple, netEase, spotify, qq, kugou, kuwo

        var title: String {
            switch self {
            case .apple: "Apple Music"
            case .netEase: "网易云音乐"
            case .spotify: "Spotify"
            case .qq: "QQ 音乐"
            case .kugou: "酷狗音乐"
            case .kuwo: "酷我音乐"
            }
        }

        var names: [String] {
            switch self {
            case .apple: ["apple music", "苹果音乐", "apple音乐", "apple music app", "com.apple.music"]
            case .netEase: ["网易云音乐", "网易云", "网易音乐", "网语音乐", "netease cloud music", "netease music", "neteasecloudmusic", "neteasemusic", "neteasemusic.app", "netease", "com.netease.163music", "music.163.com"]
            case .spotify: ["spotify", "com.spotify.client"]
            case .qq: ["qq音乐", "qq 音乐", "qq music", "com.tencent.qqmusicmac"]
            case .kugou: ["酷狗音乐", "酷狗", "kugou", "com.kugou.kugoumusic"]
            case .kuwo: ["酷我音乐", "酷我", "kuwo", "cn.kuwo.kuwomusic"]
            }
        }

        var bundleIDs: [String] {
            switch self {
            case .apple: ["com.apple.music"]
            case .netEase: ["com.netease.163music", "com.netease.163music.lite"]
            case .spotify: ["com.spotify.client"]
            case .qq: ["com.tencent.qqmusicmac", "com.tencent.qqmusic"]
            case .kugou: ["com.kugou.kugoumusic", "com.kugou.music"]
            case .kuwo: ["cn.kuwo.kuwomusic", "com.kuwo.kuwomusic"]
            }
        }

        var webHosts: [String] {
            switch self {
            case .apple: ["music.apple.com"]
            case .netEase: ["music.163.com", "163cn.tv"]
            case .spotify: ["spotify.com", "spotify.link"]
            case .qq: ["y.qq.com", "qqmusic.qq.com"]
            case .kugou: ["kugou.com"]
            case .kuwo: ["kuwo.cn"]
            }
        }
    }

    enum DestinationChange: Sendable {
        case opened(Player)
        case closed(Player)
    }

    enum SingleTrack: Equatable {
        case named(String)
        case selected(change: Bool, sameArtist: Bool)
    }

    struct Turn {
        let request: String
        let player: Player?
        let continuedRequest: String?
        let song: String?
        let refersToPlayback: Bool
        let previousWindow: PiriDesktopWindow?
        let playback: PiriDesktopPlayback?

        var usesDesktop: Bool { player.map { $0 != .apple } ?? false }
        var requiresDesktopSurface: Bool { usesDesktop && !refersToPlayback }
    }

    /// A destination belongs to the current conversation. The native open/observe
    /// receipt binds it, while the user's next music turn can explicitly replace it.
    struct Session {
        private(set) var target: Player?
        private var lastTrackRequest: String?
        private var desktopWindow: PiriDesktopWindow?
        private var desktopPlayback: PiriDesktopPlayback?

        mutating func apply(_ result: PiToolResult) {
            apply(result.musicDestinationChange, window: result.desktopWindow, playback: result.desktopPlayback)
        }

        mutating func apply(_ change: DestinationChange?, window: PiriDesktopWindow? = nil,
                            playback: PiriDesktopPlayback? = nil) {
            switch change {
            case .opened(let player): target = player
            case .closed(let player):
                if target == player { target = nil }
                if PiriMusicRouting.player(forBundleID: desktopWindow?.bundleID) == player { desktopWindow = nil }
                if PiriMusicRouting.player(forBundleID: desktopPlayback?.window.bundleID) == player { desktopPlayback = nil }
            case nil: break
            }
            if let window { desktopWindow = window }
            if let playback { desktopPlayback = playback }
        }

        @MainActor mutating func route(_ text: String, foreground: Player? = nil, desktopEnabled: Bool = true) -> Turn {
            let utterance = PiriMusicRouting.withoutOpeningInterjection(text)
            let correction = PiriMusicRouting.destinationCorrection(in: utterance)
            let continued = correction == nil ? nil : lastTrackRequest
            let request = continued ?? utterance
            let song = PiriMusicRouting.songQuery(in: request)
            let explicit = correction ?? PiriMusicRouting.requestedPlayer(in: utterance, foreground: foreground)
            let video = PiriMusicRouting.normalize(request).range(of: #"视频|影片|\bvideo\b"#, options: .regularExpression) != nil
            let singleTrack = PiriMusicRouting.singleTrack(in: request)
            let refersToPlayback = PiriMusicRouting.refersToPlayback(request)
            let correctsTrack = target != nil && !refersToPlayback && PiriMusicRouting.correctsCurrentTrack(utterance)
            let previousPlayback = desktopEnabled && refersToPlayback ? desktopPlayback : nil
            let musicTurn = song != nil || singleTrack != nil || correctsTrack || (!video && (PiriMusicRouting.quickAction(for: request) != nil
                || PiriCurrentMedia.quickOperation(for: request) != nil))
                || PiriMusicRouting.mentionsDailyRecommendations(request)
            let manualPlayer = desktopEnabled && (song != nil || PiriMusicRouting.usesForegroundForTrackSelection(singleTrack, request: request))
                ? foreground : nil
            let previousPlayer = PiriMusicRouting.player(forBundleID: previousPlayback?.window.bundleID)
            let player = explicit ?? (refersToPlayback ? target ?? previousPlayer ?? (desktopEnabled ? foreground : nil)
                : musicTurn ? target ?? manualPlayer : nil)

            let appOpenOnly = NativeAppControl.openRequestName(utterance) != nil
            if explicit == .apple, !appOpenOnly { target = .apple }
            if song != nil || singleTrack != nil {
                lastTrackRequest = request
            } else if correction == nil, !correctsTrack, !appOpenOnly {
                lastTrackRequest = nil
            }
            let playback = player == previousPlayer ? previousPlayback : nil
            let previousWindow = playback?.window ?? desktopWindow
            return Turn(request: request, player: player, continuedRequest: continued, song: song,
                        refersToPlayback: refersToPlayback, previousWindow: desktopEnabled ? previousWindow : nil,
                        playback: playback)
        }
    }

    /// Identify when a request corrects the just-selected song (e.g. "那这也不是日语歌呀", "放错了").
    static func correctsCurrentTrack(_ request: String) -> Bool {
        let text = normalize(request)
        guard text.count <= 60,
              text.range(of: #"视频|影片|\bvideo\b"#, options: .regularExpression) == nil else { return false }
        let correction = #"不是|不对|错了|放错|点错|选错|没对|并不是|也不是|\b(?:not|wrong)\b"#
        let musicCue = #"歌|曲|日语|日文|中文|国语|华语|粤语|英文|英语|韩语|\b(?:song|track|japanese|chinese|english)\b"#
        return text.range(of: correction, options: .regularExpression) != nil
            && text.range(of: musicCue, options: .regularExpression) != nil
    }

    /// Identify when a request needs the current or previously verified recording as its subject.
    /// Action requests still go through the playback and desktop input routes.
    static func refersToPlayback(_ request: String) -> Bool {
        let text = normalize(request)
        if quickAction(for: request) == "status" { return true }
        let subject = #"(?:这|那|刚才那|上一|刚播(?:放)?的|现在播(?:放)?的)(?:首(?:歌(?:曲)?|曲子)?|个歌手)|\b(?:this|that|current|previous)\s+(?:song|track|artist|singer)\b"#
        let lookup = #"了解|查|介绍|信息|资料|详情|歌名|歌手|谁(?:唱|演唱|写)|什么(?:歌|曲)|歌词|专辑|哪(?:一年|首|张)|\b(?:who|what|about|info|details|lyrics|album|look up|tell me)\b"#
        let command = #"(?:^|然后|再帮我|接着|[，,。；;])\s*(?:请|帮我|给我)?\s*(?:暂停|停止|切歌|换歌|快进|快退|重新播放|播放|点播|换一首|\b(?:pause|resume|skip|play)\b)"#
        return text.range(of: subject, options: .regularExpression) != nil
            && text.range(of: lookup, options: .regularExpression) != nil
            && text.range(of: command, options: .regularExpression) == nil
    }

    private static func destinationCorrection(in request: String) -> Player? {
        let text = normalize(request).trimmingCharacters(in: .whitespacesAndNewlines)
        let lead = #"^(?:(?:不对|不是|对)[，,]\s*)?(?:我(?:刚才)?说(?:的)?是|我的意思是|那就|改成|改用|改在|是在|用|在|从)\s*(?:(?:在|用|从)\s*)?"#
        let suffix = #"\s*(?:桌面(?:端|版|客户端)|客户端)?\s*(?:里面|里边|里|中|上)?\s*(?:吧|就行)?[。！？!?\s]*$"#
        return Player.allCases.first { player in
            player.names.contains { name in
                text.range(of: lead + appQualifier + NSRegularExpression.escapedPattern(for: name) + suffix,
                           options: .regularExpression) != nil
            }
        }
    }

    static func songQuery(in request: String) -> String? {
        let text = withoutOpeningInterjection(request)
        let action = #"(?:(?:请|帮我|给我|再|另外)\s*)*(?:"# + namedTrackAction + #"|(?:播放|放|播|play\b|listen to\b)\s+)"#
        guard let prefix = text.range(of: selectionLead + selectionScope + action,
                                      options: [.regularExpression, .caseInsensitive]) else { return nil }
        let delimiters = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "。！!？?，,；;"))
        let titleMarkers = CharacterSet(charactersIn: "「」『』《》“”\"")
        let query = text[prefix.upperBound...]
            .trimmingCharacters(in: delimiters)
            .replacingOccurrences(of: #"^(?:这首|那首|这个|那个)(?:\s+|(?=[「『《“\"A-Za-z0-9]))"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*(?:吧|好吗|可以吗)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: delimiters.union(titleMarkers))
        guard !query.isEmpty, query.count <= 150,
              normalize(query).range(of: "^(?:" + unspecifiedSong + "|" + sameArtistSong
                + #"|这首|那首|这个|那个|刚才那首|(?:a |one )?(?:chinese |english |japanese )?(?:song|track|music))(?:吧|好吗)?$|[。；;\n]|然后|接着"#,
                options: .regularExpression) == nil else { return nil }
        return query
    }

    static func singleTrack(in request: String) -> SingleTrack? {
        let request = withoutOpeningInterjection(request)
        if let standalone = standaloneTrack(in: request) { return standalone }
        // An opening step is already verified by the time the final one-track action runs.
        let continuation = #"\s*[,，]?\s*(?:然后|接着)\s*"#
        guard let boundary = request.range(of: continuation, options: .regularExpression),
              let app = NativeAppControl.openRequestName(String(request[..<boundary.lowerBound])),
              player(forAppName: app) != nil else { return nil }
        let next = String(request[boundary.upperBound...]).replacingOccurrences(
            of: #"^(?:去|在|到|从)\s*[^，,。！？;；\n]{1,24}?(?:里面|里边|当中|里|中)\s*"#,
            with: "", options: .regularExpression)
        return standaloneTrack(in: next)
    }

    private static func standaloneTrack(in request: String) -> SingleTrack? {
        let text = normalize(request).trimmingCharacters(in: .whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "。！？!?.")))
        let lead = selectionLead + selectionScope + #"(?:(?:请|帮我|给我|再|随便|另外)\s*)*"#
        let count = #"\s*(?:一首|一曲|首)\s*"#
        let end = #"(?:吧|好吗|就行)?$"#
        if text.range(of: lead + #"(?:换(?:个)?|切)"# + count + "(?:" + unspecifiedSong + "|" + sameArtistSong + ")?" + end,
                      options: .regularExpression) != nil {
            return .selected(change: true, sameArtist: text.range(of: sameArtistSong, options: .regularExpression) != nil)
        }
        if text.range(of: lead + #"(?:播放|播|来|放|听|点(?:播)?|找|挑(?:选)?|选)"# + count
            + "(?:" + unspecifiedSong + "|" + sameArtistSong + #")(?:来听|放|播放)?"# + end,
                      options: .regularExpression) != nil
            || text.range(of: #"^(?:please\s+)?(?:play|pick|choose)\s+(?:(?:me|us)\s+)?(?:a|one)\s+(?:chinese\s+|japanese\s+|english\s+)?(?:song|track)(?:,?\s+please)?$"#,
                          options: .regularExpression) != nil {
            return .selected(change: false, sameArtist: text.range(of: sameArtistSong, options: .regularExpression) != nil)
        }
        // A single completion may only end a standalone playback request.
        guard text.range(of: #"[，,。！？!?；;\n]|然后|接着|之后|和再|\band\s+then\b"#,
                         options: .regularExpression) == nil,
              let title = songQuery(in: request) else { return nil }
        return .named(title)
    }

    static func usesForegroundForTrackSelection(_ intent: SingleTrack?, request: String) -> Bool {
        switch intent {
        case .named, .selected(change: true, sameArtist: _), .selected(change: false, sameArtist: true): return true
        case .selected(change: false, sameArtist: false):
            return normalize(request).range(of: #"点(?:播)?\s*(?:一首|一曲|首)"#, options: .regularExpression) != nil
        case nil: return false
        }
    }

    static func requestedPlayer(in request: String, foreground: Player? = nil) -> Player? {
        if let app = NativeAppControl.openRequestName(request), let player = player(forAppName: app) { return player }
        let request = normalize(request)
        var selected: Player?
        let clauses = request.components(separatedBy: CharacterSet(charactersIn: "。！？；，,;!?\n"))
        for clause in clauses {
            let text = clause.trimmingCharacters(in: .whitespacesAndNewlines)
            var matches: [(position: String.Index, player: Player)] = []
            for player in Player.allCases {
                for name in player.names {
                    let literal = NSRegularExpression.escapedPattern(for: name)
                    let bounded = name.first?.isASCII == true ? "(?<![a-z0-9])" + literal + "(?![a-z0-9])" : literal
                    let prefix = #"(?:切换到|切到|切成|切换成|改成|改用|切换至|换到|换成|换用|使用|用|打开|启动|查看|看看|控制|操作|暂停|让|进入|(?:open|start|use|switch\s+to)\s+|(?:play|listen|pause|resume|search|find|choose)\b[^,;!?]{0,64}\b(?:on|in|with|from)\s+)"#
                    let section = #"\s*(?:的|’s|'s)?\s*[「『“"《]?(?:"# + dailySection + #")[」』”"》]?"#
                    let location = #"(?:里面|里边|当中|里|中|上)?"#
                    let action = #"\s*(?:(?:帮我|给我|请|现在)\s*)*(?:"# + namedTrackAction
                        + #"|(?:播放|挑(?:选)?|选|找|搜索|放|暂停|继续|切|打开|查看)(?!过))"#
                    let suffix = appQualifier + "(?:" + section + ")?" + location
                    let bareAction = #"\s*(?:给我)?(?:"# + namedTrackAction
                        + #"|放|播|暂停|继续|停止|搜索|听(?!过)|下一首|上一首|打开|play\b|pause\b|resume\b)"#
                    let locative = #"(?:在|从|到)"# + appQualifier + bounded + suffix + action
                    let namedSection = "^" + bounded + appQualifier + section + location + "(?:\\s*$|" + action + ")"
                    let patterns = [prefix + appQualifier + bounded, "^" + bounded + "(?:\\s*$|" + suffix + bareAction + ")",
                                    locative, namedSection]
                    for pattern in patterns {
                        guard let range = text.range(of: pattern, options: [.regularExpression]) else { continue }
                        let context = text[..<range.lowerBound]
                        guard context.range(of: #"(?:不|不要|不用|不想|别|无需|不再|禁止|没有让你|don't|do not|don't want to|never|without|not|instead of|used to)\s*(?:帮我|给我|再)?\s*$"#,
                                            options: [.regularExpression]) == nil else { continue }
                        matches.append((range.lowerBound, player))
                    }
                }
            }
            if let last = matches.max(by: { $0.position < $1.position }) { selected = last.player }
        }
        if let selected { return selected }
        guard foreground == .netEase else { return nil }
        let followUp = #"(?:再|接着|然后)\s*(?:点击|点开|点|选择|选中)\s*第[零一二两三四五六七八九十0-9]+"#
        let scoped = "(?:在|从|用)\\s*" + currentSurface + "|(?:" + dailySection + #")(?:里面|里边|中|里)\s*(?:找|挑|选|播放|放)|"# + followUp
        return request.range(of: #"^(?:(?:请|帮我|麻烦)\s*)*(?:"# + scoped + ")",
                             options: .regularExpression) == nil ? nil : foreground
    }

    static func mentionsDailyRecommendations(_ request: String) -> Bool {
        normalize(request).range(of: dailySection, options: .regularExpression) != nil
    }

    static func desktopPlaylistPlayer(in request: String) -> Player? {
        guard let player = requestedPlayer(in: request), player != .apple else { return nil }
        let text = normalize(request)
        let lists = #"(?:我的(?:收藏的|创建的)?歌单|我(?:收藏|创建)的歌单|(?:^|\b)my (?:saved )?playlists?\b)"#
        let appNavigation = #"打开|进入|去|到|查看|找|选|挑|浏览|\b(?:open|browse|find|choose|go to)\b"#
        guard text.range(of: lists, options: .regularExpression) != nil,
              text.range(of: appNavigation, options: .regularExpression) != nil,
              text.range(of: #"网页版|网站|浏览器|后台|虚拟(?:工作)?屏|\b(?:web app|in the browser|background)\b|https?://"#,
                         options: .regularExpression) == nil else { return nil }
        return player
    }

    static func resumedDesktopPlaylist(_ followUp: String, previous: String?) -> String? {
        guard let previous, desktopPlaylistPlayer(in: previous) != nil else { return nil }
        let text = normalize(followUp).trimmingCharacters(in: .whitespacesAndNewlines)
        let confirmation = #"(?:(?:(?:我)?(?:已经|刚刚|刚才|现在|已|刚)?\s*(?:打开|切到)(?:了|好了)?|已开(?:了)?)[，,。\s]*)?"#
        let continuation = #"(?:(?:请|麻烦|那就|请你|可以)\s*)*(?:继续(?:操作|吧)?|接着(?:做|操作|来))(?:吧|一下|就行)?[。.!！\s]*$"#
        return text.range(of: "^" + confirmation + continuation, options: .regularExpression) == nil ? nil : previous
    }

    static func player(forBundleID identifier: String?) -> Player? {
        guard let id = identifier?.lowercased() else { return nil }
        return Player.allCases.first { player in
            player.bundleIDs.contains { id == $0 || id.hasPrefix($0 + ".") }
        }
    }

    static func player(forAppName name: String) -> Player? {
        let key = normalize(NativeAppControl.applicationName(name)).trimmingCharacters(in: .whitespacesAndNewlines)
        if ["music", "music.app", "音乐", "音乐.app"].contains(key) { return .apple }
        return player(forBundleID: key) ?? Player.allCases.first { $0.names.contains(key) }
    }

    static func player(forURL url: URL) -> Player? {
        guard let host = url.host?.lowercased() else { return nil }
        return Player.allCases.first { player in
            player.webHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

    static func mayUse(_ player: Player?, for request: String) -> Bool {
        guard let player else { return true }
        return (requestedPlayer(in: request) ?? .apple) == player
    }

    static func explicitlyQuits(_ player: Player, in request: String) -> Bool {
        let clauses = normalize(request).components(separatedBy: CharacterSet(charactersIn: "。！？；，,;!?\n"))
        let quitVerb = #"(?:关闭|退出|关掉|关了|关一下|退掉|退了|停掉|结束|杀掉|(?:quit|close|exit|terminate)\b)"#
        let qualifier = #"\s*(?:桌面(?:上|端|版)?(?:的)?\s*|电脑上的\s*|mac\s*上的\s*|客户端\s*|the\s+)*"#
        let tail = #"\s*(?:这个|那个)?\s*(?:客户端|桌面端|桌面版|软件|应用|app|窗口)?\s*(?:给\s*)?"#
        return clauses.contains { clause in
            guard clause.range(of: #"(?:不|别|不要|不用|don't|do\s+not|never)\s*(?:帮我|给我|先)?\s*"# + quitVerb,
                               options: .regularExpression) == nil else { return false }
            return player.names.contains { name in
                let literal = NSRegularExpression.escapedPattern(for: name)
                let bounded = name.first?.isASCII == true ? "(?<![a-z0-9])" + literal + "(?![a-z0-9])" : literal
                let verbFirst = quitVerb + qualifier + bounded
                let baObjectFirst = #"(?:把|将)\s*"# + qualifier + bounded + tail + quitVerb
                return clause.range(of: verbFirst, options: .regularExpression) != nil
                    || clause.range(of: baObjectFirst, options: .regularExpression) != nil
            }
        }
    }

    static func explicitlyOpensMusicWindow(_ request: String) -> Bool {
        let lead = request.range(of: #"(?i)\s+(?:and(?:\s+then)?|then)\s+(?:play|search|find|select|click|open|show)\b"#, options: .regularExpression)
            .map { String(request[..<$0.lowerBound]) } ?? request
        if let name = NativeAppControl.openRequestName(lead), player(forAppName: name) == .apple { return true }
        let clauses = normalize(request).components(separatedBy: CharacterSet(charactersIn: "。！？；，,;!?\n"))
        return clauses.contains { clause in
            let text = clause.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.range(of: #"^(?:(?:然后|再|请|帮我|麻烦)\s*)*(?:打开|显示|切到|启动|切换到|(?:open|launch|show|switch\s+to)\s+)\s*(?:mac\s*上的\s*|原生|the\s+)?(?:apple music|苹果音乐|apple音乐|音乐|music)(?:\s*(?:app|应用|窗口|application|window))?\s*(?:吧)?$"#,
                              options: .regularExpression) != nil
        }
    }

    static func explicitlyOpensMusicPage(_ request: String) -> Bool {
        if explicitlyOpensMusicWindow(request) { return true }
        let text = normalize(request).trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), player(forURL: url) == .apple { return true }
        return text.range(of: #"^(?:(?:请|帮我|请帮我|麻烦|please\s+)\s*)*(?:打开|查看|显示|open\b|view\b|show\b)[^。！？!?\n]{0,120}(?:页面|链接|详情|apple music|音乐目录|music\.apple\.com)"#,
                          options: .regularExpression) != nil
    }

    /// These are complete, unambiguous transport utterances. Searches and requests such as
    /// "play something for studying" are still understood by the configured language model.
    static func quickAction(for request: String) -> String? {
        let request = withoutOpeningInterjection(request)
        if wantsJapaneseDiscovery(request) { return "play_japanese" }
        let trimmed = normalize(request).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "。！？!?.,")))
        let command = trimmed.replacingOccurrences(of: #"^(?:请帮我|帮我|请|给我|please\s+|could you\s+)"#,
                                                    with: "", options: [.regularExpression])
        if let action = transport[command] { return action }
        if command.range(of: #"^(?:(?:nothing|no thanks)[.!,]?\s+)?(?:just\s+)?i\s+(?:just\s+)?(?:want|would like)\s+to\s+(?:listen to|play)\s+(?:some\s+)?music$"#,
                         options: .regularExpression) != nil { return "play" }
        let unqualified = command
            .replacingOccurrences(of: #"^(?:用|让|在)?\s*(?:apple music|苹果音乐|apple音乐)\s*(?:里面|里|中|上)?\s*"#,
                                  with: "", options: [.regularExpression])
            .replacingOccurrences(of: #"\s+(?:on|in|with) apple music$"#, with: "", options: [.regularExpression])
        guard unqualified != command else { return nil }
        if unqualified == "暂停" { return "pause" }
        if unqualified == "继续" { return "resume" }
        if unqualified == "播放" { return "play" }
        return transport[unqualified]
    }

    static func wantsJapaneseDiscovery(_ request: String) -> Bool {
        let punctuation = CharacterSet(charactersIn: "。！？!?.,")
        let text = normalize(request).trimmingCharacters(in: .whitespacesAndNewlines.union(punctuation))
        let compact = text.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        let phrases = [
            (compact, #"^(?:请|麻烦)?(?:帮我|给我)?(?:(?:在|用|让)(?:applemusic|苹果音乐|apple音乐)(?:上|里|中)?(?:帮我|给我)?)?(?:放|播|播放|来|听|我想听|想听)(?:给我)?(?:一首|首|一曲)(?:日语歌(?:曲)?|日文歌(?:曲)?|日本流行(?:音乐|歌(?:曲)?)|j[-‐‑]?pop(?:歌(?:曲)?)?)(?:吧|好吗)?$"#),
            (text, #"^(?:(?:please|could you|can you)\s+)?play\s+(?:(?:me|us)\s+)?(?:one|a)\s+(?:japanese|j[-‐‑]?pop)\s+(?:song|track)(?:\s+(?:on|in|with)\s+apple music)?(?:,?\s+please)?$"#),
            (compact, #"^(?:applemusic(?:で|に))?(?:日本[语語]の(?:曲|歌)|j[-‐‑]?pop(?:の曲)?)(?:を)?(?:一曲|1曲)?(?:かけて|流して|再生して)(?:ください)?$"#)
        ]
        let matches = phrases.contains { phrase, pattern in
            phrase.range(of: pattern, options: .regularExpression) != nil
        }
        return matches && mayUse(.apple, for: request)
    }

    private static func normalize(_ text: String) -> String {
        let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        return simplified.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "\u{2019}", with: "'")
    }

    private static func withoutOpeningInterjection(_ request: String) -> String {
        request.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:(?:哦|噢|嗯|呃|唔|啊|哎|oh|um|uh)[，,。.!！\s]+)+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
    }

    private static let transport = [
        "放歌": "play", "放首歌": "play", "放一首歌": "play", "播放音乐": "play", "播放歌曲": "play", "放点音乐": "play",
        "听点音乐": "play", "我想听歌": "play", "我想听音乐": "play", "我就想听点音乐": "play",
        "继续播放音乐": "resume", "继续播放": "resume", "恢复播放": "resume", "恢复播放音乐": "resume",
        "play music": "play", "play some music": "play", "resume music": "resume", "resume playback": "resume",
        "音楽を再生して": "play", "音楽を再開して": "resume",
        "暂停音乐": "pause", "暂停播放": "pause", "暂停播放音乐": "pause",
        "pause music": "pause", "pause playback": "pause", "音楽を一時停止して": "pause",
        "停止播放音乐": "stop", "停止音乐": "stop", "stop music": "stop", "音楽を止めて": "stop",
        "下一首": "next", "切下一首": "next", "播放下一首": "next", "换一首": "next", "换首": "next", "skip this song": "next",
        "next song": "next", "next track": "next", "次の曲": "next", "次の曲にして": "next",
        "上一首": "previous", "切回上一首": "previous", "previous song": "previous", "previous track": "previous",
        "前の曲": "previous", "前の曲に戻して": "previous",
        "这是什么歌": "status", "现在放的什么歌": "status", "现在播放的是什么歌": "status",
        "正在播放什么歌": "status", "what song is this": "status", "what's playing": "status",
        "何の曲": "status", "今流れている曲は何": "status"
    ]
}
