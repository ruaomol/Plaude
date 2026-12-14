import AppKit
import ApplicationServices
import Foundation

struct PiriAppleMusicNowPlaying: Decodable, Equatable, Sendable {
    enum Status: String, Decodable, Equatable, Sendable {
        case playing, paused, stopped
    }

    var status: Status
    var title: String?
    var artist: String?
    var album: String?
    var trackID: String?
    var position: Double?
    var duration: Double?
    var volume: Int?
    var shuffle: Bool?
    var repeatMode: PiriAppleMusicPlayback.RepeatMode?
    var artwork: String?
    var itemLink: String?

    var isPlaying: Bool { status == .playing }

    var artworkURL: URL? {
        guard let artwork, artwork.utf8.count <= 2_048 else { return nil }
        let resolved = artwork.replacingOccurrences(of: "{w}", with: "192")
            .replacingOccurrences(of: "{h}", with: "192")
            .replacingOccurrences(of: "{f}", with: "jpg")
        guard !resolved.contains("{"), !resolved.contains("}"),
              let url = URL(string: resolved), Self.isArtworkCDN(url) else { return nil }
        return url
    }

    static func isArtworkCDN(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased() else { return false }
        return parts.scheme == "https" && (parts.port == nil || parts.port == 443)
            && parts.user == nil && parts.password == nil && (host == "mzstatic.com" || host.hasSuffix(".mzstatic.com"))
    }

    @MainActor var appleMusicURL: URL? {
        guard let itemLink, itemLink.utf8.count <= 2_048, let url = URL(string: itemLink) else { return nil }
        return PiriAppleMusicCatalog.itemURL(url)
    }
}

/// Music's public Apple Events interface. The target is always Music.app's current process.
@MainActor
final class PiriAppleMusicPlayback {
    enum Kind: String, Sendable {
        case song, album, artist, playlist
    }

    enum RepeatMode: String, Decodable, Sendable {
        case off, one, all
    }

    struct LibraryQuery: Sendable {
        let term: String
        let kind: Kind
        let artist: String?

        init(term: String, kind: Kind = .song, artist: String? = nil) {
            self.term = term.trimmingCharacters(in: .whitespacesAndNewlines)
            self.kind = kind
            let name = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.artist = name?.isEmpty == false ? name : nil
        }
    }

    struct LibraryItem: Equatable, Sendable {
        let id: String
        let kind: Kind
        let title: String
        let artist: String?
        let album: String?

        var label: String {
            [title, artist, kind == .song ? album : nil].compactMap { $0?.isEmpty == false ? $0 : nil }
                .joined(separator: " · ")
        }
    }

    enum Action: Sendable {
        case status, play, pause, stop, next, previous
        case volume(Int), seek(Double), shuffle(Bool), repeatMode(RepeatMode), favorite(Bool)
        case search(LibraryQuery), playLibrary(LibraryQuery), playLibraryItem(String)

        fileprivate var canStartMusic: Bool {
            switch self {
            case .play, .search, .playLibrary, .playLibraryItem: true
            default: false
            }
        }
    }

    struct Receipt: Sendable {
        var state: PiriAppleMusicNowPlaying?
        var matches: [LibraryItem] = []
        let message: String
    }

    enum Failure: LocalizedError, Sendable {
        case notRunning
        case applicationMissing
        case authorization
        case foregroundPermissionRequired
        case noMatch
        case ambiguous([LibraryItem])
        case groupPlaybackUnavailable
        case invalidRequest(String)
        case unconfirmed(String)
        case event(Int)

        var errorDescription: String? {
            switch self {
            case .notRunning: "Apple Music 尚未播放。"
            case .applicationMissing: "没有找到这台 Mac 的 Apple Music 应用。"
            case .authorization: "请在「系统设置 → 隐私与安全性 → 自动化」中允许 Plaude 控制“音乐”。"
            case .foregroundPermissionRequired: "请先用语音或键入发出一条 Apple Music 指令，完成系统授权。"
            case .noMatch: "没有在 Apple Music 资料库找到匹配项。"
            case .ambiguous(let options):
                "资料库有多个匹配项。请确认其中一项。\n" + options.prefix(5).map(\.label).joined(separator: "\n")
            case .groupPlaybackUnavailable: "Music 的本机资料库提供了这些歌曲。整张专辑或歌手队列需通过 Apple Music 目录播放。"
            case .invalidRequest(let message), .unconfirmed(let message): message
            case .event(let code): "Apple Music 未能完成这项操作（\(code)）。"
            }
        }

        var allowsCatalogFallback: Bool {
            switch self {
            case .noMatch, .groupPlaybackUnavailable: true
            default: false
            }
        }
    }

    static let shared = PiriAppleMusicPlayback()
    static let bundleID = "com.apple.Music"
    private let transport = AppleMusicEvents()

    func run(_ action: Action, allowPrompt: Bool = true,
             beforePlay: (@MainActor @Sendable () -> Void)? = nil,
             valid: @escaping @MainActor () -> Bool = { true }) async throws -> Receipt {
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        try Self.validate(action)
        var running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
            .first(where: { !$0.isTerminated })
        if running == nil, action.canStartMusic {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else {
                throw Failure.applicationMissing
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.hides = true
            configuration.addsToRecentItems = false
            running = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
        if case .status = action, running == nil {
            return Receipt(state: .init(status: .stopped), message: "Apple Music 没有播放。")
        }
        guard let running else { throw Failure.notRunning }
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        let target = running.processIdentifier
        try await transport.authorize(pid: target, allowPrompt: allowPrompt, valid: valid)
        let receipt = try await transport.perform(action, pid: target, beforePlay: beforePlay, valid: valid)
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        return receipt
    }

    private static func validate(_ action: Action) throws {
        switch action {
        case .volume(let value) where !(0...100).contains(value):
            throw Failure.invalidRequest("Apple Music 音量需要 0 到 100 的整数。")
        case .seek(let value) where !value.isFinite || value < 0 || value > 86_400:
            throw Failure.invalidRequest("请提供有效的播放位置（秒）。")
        case .search(let query), .playLibrary(let query):
            guard !query.term.isEmpty, query.term.count <= 160, (query.artist?.count ?? 0) <= 160 else {
                throw Failure.invalidRequest("请提供歌名、专辑、歌手或播放列表的名称。")
            }
        case .playLibraryItem(let id):
            guard id.utf8.count <= 64, let separator = id.firstIndex(of: ":"),
                  Kind(rawValue: String(id[..<separator])) != nil,
                  id[id.index(after: separator)...].utf8.count == 16,
                  id[id.index(after: separator)...].utf8.allSatisfy(Self.isASCIIHex) else {
                throw Failure.invalidRequest("请使用 Apple Music 资料库返回的编号。")
            }
        default: break
        }
    }

    private static func isASCIIHex(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}

/// The wait-for-reply Apple Events run serially away from the UI thread.
private actor AppleMusicEvents {
    typealias Playback = PiriAppleMusicPlayback
    typealias Descriptor = NSAppleEventDescriptor

    private var processing = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func authorize(pid: pid_t, allowPrompt: Bool,
                   valid: @escaping @MainActor () -> Bool) async throws {
        try Task.checkCancellation()
        guard await valid() else { throw CancellationError() }
        let target = Descriptor(processIdentifier: pid)
        guard let address = target.aeDesc else { throw Playback.Failure.event(Int(errAEWrongDataType)) }
        let status = AEDeterminePermissionToAutomateTarget(address, OSType(typeWildCard),
                                                         OSType(typeWildCard), allowPrompt)
        if status != noErr { throw Self.failure(code: Int(status)) }
    }

    func perform(_ action: Playback.Action, pid: pid_t,
                 beforePlay: (@MainActor @Sendable () -> Void)?,
                 valid: @escaping @MainActor () -> Bool) async throws -> Playback.Receipt {
        await beginOperation()
        defer { endOperation() }
        try Task.checkCancellation()
        guard await valid() else { throw CancellationError() }
        let music = try Connection(pid: pid)
        switch action {
        case .status:
            let state = try music.snapshot()
            return .init(state: state, message: Self.describe(state))
        case .play:
            await beforePlay?()
            guard await valid(), !Task.isCancelled else { throw CancellationError() }
            try music.command("Play")
            let state = try await verify(music) { $0.status == .playing }
            return .init(state: state, message: Self.describe(state))
        case .pause:
            let before = try music.snapshot()
            guard before.status != .stopped else { throw Playback.Failure.notRunning }
            if before.isPlaying { try music.command("Paus") }
            let state = try await verify(music) { $0.status == .paused }
            return .init(state: state, message: "已暂停 Apple Music。")
        case .stop:
            try music.command("Stop")
            let state = try await verify(music) { $0.status == .stopped }
            return .init(state: state, message: "已停止 Apple Music。")
        case .next, .previous:
            let before = try music.snapshot()
            guard before.status != .stopped else { throw Playback.Failure.notRunning }
            let prev: Bool
            if case .previous = action { prev = true } else { prev = false }
            try music.command(prev ? "Prev" : "Next")
            let state = try await verify(music) {
                $0.status != .stopped && (
                    $0.trackID != before.trackID || $0.title != before.title ||
                    (prev && ($0.position ?? 0) + 1 < (before.position ?? 0))
                )
            }
            return .init(state: state, message: Self.describe(state))
        case .volume(let value):
            try music.set("pVol", value: Descriptor(int32: Int32(value)))
            let state = try music.snapshot()
            guard state.volume == value else { throw Self.notConfirmed }
            return .init(state: state, message: "Apple Music 音量为 \(value)%。")
        case .seek(let seconds):
            let before = try music.snapshot()
            guard before.status != .stopped, before.title != nil else { throw Playback.Failure.notRunning }
            if let duration = before.duration, duration > 0, seconds >= duration {
                throw Playback.Failure.invalidRequest("这个播放位置超出了当前歌曲的长度。")
            }
            try music.set("pPos", value: Descriptor(double: seconds))
            let state = try await verify(music) { value in
                guard let position = value.position else { return false }
                return abs(position - seconds) < 1.5
            }
            return .init(state: state, message: "已跳到约 \(Int(seconds.rounded())) 秒。")
        case .shuffle(let enabled):
            try music.set("pShE", value: Descriptor(boolean: enabled))
            let state = try music.snapshot()
            guard state.shuffle == enabled else { throw Self.notConfirmed }
            return .init(state: state, message: enabled ? "已开启随机播放。" : "已关闭随机播放。")
        case .repeatMode(let mode):
            let code: String
            switch mode {
            case .off: code = "kRpO"
            case .one: code = "kRp1"
            case .all: code = "kAll"
            }
            try music.set("pRpt", value: Descriptor(enumCode: Self.ostype(code)))
            let state = try music.snapshot()
            guard state.repeatMode == mode else { throw Self.notConfirmed }
            return .init(state: state, message: mode == .off ? "已关闭循环播放。" :
                (mode == .one ? "已开启单曲循环。" : "已开启列表循环。"))
        case .favorite(let enabled):
            let track = music.currentTrack()
            try music.set("pLov", of: track, value: Descriptor(boolean: enabled))
            guard try music.get("pLov", of: track)?.booleanValue == enabled else { throw Self.notConfirmed }
            return .init(state: try music.snapshot(), message: enabled ? "已收藏当前歌曲。" : "已取消收藏当前歌曲。")
        case .search(let query):
            let items = try music.library(query, exact: false).map(\.item)
            guard !items.isEmpty else { throw Playback.Failure.noMatch }
            return .init(matches: items, message: Self.matches(items))
        case .playLibrary(let query):
            let matches = try music.library(query, exact: true)
            guard let first = matches.first else { throw Playback.Failure.noMatch }
            guard matches.count == 1 else { throw Playback.Failure.ambiguous(matches.map(\.item)) }
            guard query.kind == .song || query.kind == .playlist else { throw Playback.Failure.groupPlaybackUnavailable }
            let state = try await play(first, in: music, beforePlay: beforePlay, valid: valid)
            return .init(state: state, message: Self.describe(state))
        case .playLibraryItem(let id):
            let item = try music.libraryItem(id)
            let state = try await play(item, in: music, beforePlay: beforePlay, valid: valid)
            return .init(state: state, message: Self.describe(state))
        }
    }

    private func beginOperation() async {
        if processing {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            processing = true
        }
    }

    private func endOperation() {
        if waiting.isEmpty {
            processing = false
        } else {
            waiting.removeFirst().resume()
        }
    }

    private func play(_ match: Match, in music: Connection, beforePlay: (@MainActor @Sendable () -> Void)?,
                      valid: @MainActor () -> Bool) async throws -> PiriAppleMusicNowPlaying {
        if match.item.kind == .playlist {
            guard (try music.count("cTrk", in: match.descriptor)) > 0 else {
                throw Playback.Failure.invalidRequest("这个 Apple Music 播放列表里没有歌曲。")
            }
        }
        await beforePlay?()
        guard await valid(), !Task.isCancelled else { throw CancellationError() }
        try music.command("Play", direct: match.descriptor)
        let state = try await verify(music) { state in
            guard state.isPlaying else { return false }
            if match.item.kind == .playlist {
                return (try? music.get("pPIS", of: music.currentPlaylist())?.stringValue) == match.persistentID
            }
            return state.trackID == match.persistentID ||
                (Self.key(state.title) == Self.key(match.item.title) && Self.key(state.artist) == Self.key(match.item.artist))
        }
        return state
    }

    private func verify(_ music: Connection, matches: (PiriAppleMusicNowPlaying) -> Bool) async throws -> PiriAppleMusicNowPlaying {
        for attempt in 0..<6 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(80)) }
            try Task.checkCancellation()
            let state = try music.snapshot()
            if matches(state) { return state }
        }
        throw Self.notConfirmed
    }

    private static var notConfirmed: Playback.Failure {
        .unconfirmed("Apple Music 已接收指令，播放状态未确认。")
    }

    private static func describe(_ state: PiriAppleMusicNowPlaying) -> String {
        guard state.status != .stopped else { return "Apple Music 没有播放。" }
        guard let title = state.title else {
            return state.isPlaying ? "Apple Music 正在播放。" : "Apple Music 已暂停。"
        }
        let name = [title, state.artist, state.album].compactMap { $0 }.joined(separator: " · ")
        return state.isPlaying ? "Apple Music 正在播放 \(name)。" : "Apple Music 已暂停 \(name)。"
    }

    private static func matches(_ items: [Playback.LibraryItem]) -> String {
        "Apple Music 资料库匹配项\n" + items.map { "\($0.label) [\($0.id)]" }.joined(separator: "\n")
    }

    private static func key(_ value: String?) -> String {
        (value ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func ostype(_ chars: String) -> OSType {
        chars.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }

    private static func failure(code: Int) -> Playback.Failure {
        switch code {
        case Int(errAEEventNotPermitted): .authorization
        case Int(errAEEventWouldRequireUserConsent): .foregroundPermissionRequired
        case -600, -609: .notRunning
        default: .event(code)
        }
    }

    private struct Match {
        let item: Playback.LibraryItem
        let persistentID: String
        let descriptor: Descriptor
    }

    private struct Connection {
        let target: Descriptor
        private let application = Descriptor.null()
        private let libraryClass = "cLiP"

        init(pid: pid_t) throws {
            guard pid > 0 else { throw Playback.Failure.notRunning }
            target = Descriptor(processIdentifier: pid)
        }

        func snapshot() throws -> PiriAppleMusicNowPlaying {
            guard let rawStatus = try get("pPlS")?.enumCodeValue else { throw notConfirmed }
            let status: PiriAppleMusicNowPlaying.Status
            switch rawStatus {
            case ostype("kPSP"), ostype("kPSF"), ostype("kPSR"): status = .playing
            case ostype("kPSp"): status = .paused
            case ostype("kPSS"): status = .stopped
            default: throw notConfirmed
            }
            let repeatCode = try? get("pRpt")?.enumCodeValue
            let repeatMode: Playback.RepeatMode?
            switch repeatCode {
            case ostype("kRpO"): repeatMode = .off
            case ostype("kRp1"): repeatMode = .one
            case ostype("kAll"): repeatMode = .all
            default: repeatMode = nil
            }
            var state = PiriAppleMusicNowPlaying(status: status, volume: try? get("pVol").map { Int($0.int32Value) },
                                                  shuffle: try? get("pShE")?.booleanValue, repeatMode: repeatMode)
            guard status != .stopped else { return state }
            let track = currentTrack()
            state.title = (try? get("pnam", of: track)).flatMap(text) ?? (try? get("pStT")).flatMap(text)
            state.artist = (try? get("pArt", of: track)).flatMap(text)
            state.album = (try? get("pAlb", of: track)).flatMap(text)
            state.trackID = (try? get("pPIS", of: track)).flatMap(text)
            state.position = try? get("pPos")?.doubleValue
            state.duration = try? get("pDur", of: track)?.doubleValue
            return state
        }

        func currentTrack() -> Descriptor { property("pTrk", of: application) }
        func currentPlaylist() -> Descriptor { property("pPla", of: application) }

        func library(_ query: Playback.LibraryQuery, exact: Bool) throws -> [Match] {
            let descriptors: [Descriptor]
            if query.kind == .playlist {
                let playlists = specifier("cPly", form: OSType(formTest),
                                          key: comparison("pnam", equals: query.term, contains: !exact))
                descriptors = array(try send("core", "getd", direct: playlists))
            } else {
                let library = specifier(libraryClass, form: OSType(formAbsolutePosition), key: Descriptor(int32: 1))
                if exact {
                    let field: String
                    switch query.kind {
                    case .song: field = "pnam"
                    case .album: field = "pAlb"
                    case .artist: field = "pArt"
                    case .playlist: throw Playback.Failure.noMatch
                    }
                    let track = specifier("cTrk", form: OSType(formTest),
                                          key: comparison(field, equals: query.term), in: library)
                    descriptors = array(try send("core", "getd", direct: track))
                } else {
                    let area: String
                    switch query.kind {
                    case .song: area = "kSrS"
                    case .album: area = "kSrL"
                    case .artist: area = "kSrR"
                    case .playlist: throw Playback.Failure.noMatch
                    }
                    descriptors = array(try send("hook", "Srch", direct: library, arguments: [
                        ("pTrm", Descriptor(string: query.term)),
                        ("pAre", Descriptor(enumCode: ostype(area)))
                    ]))
                }
            }
            var matches: [Match] = []
            var seen = Set<String>()
            for ref in descriptors.prefix(exact ? 36 : 18) {
                try Task.checkCancellation()
                if query.kind == .playlist, (try? get("pSpK", of: ref)?.enumCodeValue) == ostype("kSpF") { continue }
                guard let candidate = try match(for: ref, kind: query.kind) else { continue }
                if let artist = query.artist, !Self.keyContains(candidate.item.artist, artist, exact: exact) { continue }
                if exact && !Self.keyContains(candidate.item.title, query.term, exact: true) { continue }
                let identity: String
                switch query.kind {
                case .song, .playlist: identity = candidate.persistentID
                case .album: identity = key(candidate.item.title) + "\n" + key(candidate.item.artist)
                case .artist: identity = key(candidate.item.title)
                }
                guard seen.insert(identity).inserted else { continue }
                matches.append(candidate)
                if matches.count == 8 { break }
            }
            if exact, descriptors.count > 36, matches.count == 1, query.kind == .song {
                throw Playback.Failure.invalidRequest("该歌名有多个资料库结果，请再给出歌手或专辑。")
            }
            return matches.sorted {
                (key($0.item.title) == key(query.term)) && (key($1.item.title) != key(query.term))
            }
        }

        func libraryItem(_ id: String) throws -> Match {
            let parts = id.split(separator: ":", maxSplits: 1)
            guard let kind = Playback.Kind(rawValue: String(parts[0])) else { throw Playback.Failure.noMatch }
            guard kind == .song || kind == .playlist else { throw Playback.Failure.groupPlaybackUnavailable }
            let identifier = String(parts[1])
            let library = specifier(libraryClass, form: OSType(formAbsolutePosition), key: Descriptor(int32: 1))
            let spec = specifier(kind == .song ? "cTrk" : "cPly", form: OSType(formTest),
                                 key: comparison("pPIS", equals: identifier), in: kind == .song ? library : application)
            let result = try send("core", "getd", direct: spec)
            guard let first = array(result).first, let match = try match(for: first, kind: kind) else {
                throw Playback.Failure.noMatch
            }
            return match
        }

        private func match(for ref: Descriptor, kind: Playback.Kind) throws -> Match? {
            guard let id = try get("pPIS", of: ref).flatMap(text) else { return nil }
            let titleField: String
            switch kind {
            case .song, .playlist: titleField = "pnam"
            case .album: titleField = "pAlb"
            case .artist: titleField = "pArt"
            }
            guard let title = try get(titleField, of: ref).flatMap(text) else { return nil }
            let artist: String?
            switch kind {
            case .song: artist = try get("pArt", of: ref).flatMap(text)
            case .album: artist = try get("pAlA", of: ref).flatMap(text) ?? get("pArt", of: ref).flatMap(text)
            case .artist, .playlist: artist = nil
            }
            let album = kind == .song ? try get("pAlb", of: ref).flatMap(text) : nil
            return Match(item: .init(id: "\(kind.rawValue):\(id)", kind: kind, title: title, artist: artist, album: album),
                         persistentID: id, descriptor: ref)
        }

        private static func keyContains(_ value: String?, _ target: String, exact: Bool) -> Bool {
            let name = key(value)
            return exact ? name == key(target) : name.contains(key(target))
        }

        func count(_ type: String, in container: Descriptor) throws -> Int {
            Int(try send("core", "cnte", direct: container,
                         arguments: [("kocl", Descriptor(typeCode: ostype(type)))])?.int32Value ?? 0)
        }

        func command(_ command: String, direct: Descriptor? = nil) throws {
            _ = try send("hook", command, direct: direct)
        }

        func get(_ code: String, of container: Descriptor? = nil) throws -> Descriptor? {
            try send("core", "getd", direct: property(code, of: container ?? application))
        }

        func set(_ code: String, of container: Descriptor? = nil, value: Descriptor) throws {
            _ = try send("core", "setd", direct: property(code, of: container ?? application),
                         arguments: [("data", value)])
        }

        private func property(_ code: String, of container: Descriptor) -> Descriptor {
            specifier("prop", form: OSType(formPropertyID), key: Descriptor(typeCode: ostype(code)), in: container)
        }

        private func comparison(_ field: String, equals value: String, contains: Bool = false) -> Descriptor {
            let examined = Descriptor(descriptorType: OSType(typeObjectBeingExamined), data: nil) ?? application
            let record = Descriptor.record()
            record.setDescriptor(Descriptor(enumCode: OSType(contains ? kAEContains : kAEEquals)),
                                 forKeyword: AEKeyword(keyAECompOperator))
            record.setDescriptor(property(field, of: examined), forKeyword: AEKeyword(keyAEObject1))
            record.setDescriptor(Descriptor(string: value), forKeyword: AEKeyword(keyAEObject2))
            return record.coerce(toDescriptorType: OSType(typeCompDescriptor)) ?? record
        }

        private func specifier(_ code: String, form: OSType, key: Descriptor, in container: Descriptor? = nil) -> Descriptor {
            let record = Descriptor.record()
            record.setDescriptor(Descriptor(typeCode: ostype(code)), forKeyword: AEKeyword(keyAEDesiredClass))
            record.setDescriptor(Descriptor(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
            record.setDescriptor(key, forKeyword: AEKeyword(keyAEKeyData))
            record.setDescriptor(container ?? application, forKeyword: AEKeyword(keyAEContainer))
            return record.coerce(toDescriptorType: OSType(typeObjectSpecifier)) ?? record
        }

        private func array(_ raw: Descriptor?) -> [Descriptor] {
            guard let raw, raw.descriptorType != OSType(typeNull) else { return [] }
            if raw.descriptorType == OSType(typeObjectSpecifier) { return [raw] }
            guard raw.descriptorType == OSType(typeAEList), raw.numberOfItems > 0 else { return [] }
            return (1...min(160, raw.numberOfItems)).compactMap(raw.atIndex(_:))
        }

        private func text(_ raw: Descriptor) -> String? {
            guard let value = raw.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
            else { return nil }
            return value
        }

        private func send(_ eventClass: String, _ eventID: String, direct: Descriptor? = nil,
                          arguments: [(String, Descriptor)] = []) throws -> Descriptor? {
            try Task.checkCancellation()
            let request = Descriptor(eventClass: ostype(eventClass), eventID: ostype(eventID),
                                     targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID),
                                     transactionID: AETransactionID(kAnyTransactionID))
            if let direct { request.setParam(direct, forKeyword: AEKeyword(keyDirectObject)) }
            for (key, value) in arguments { request.setParam(value, forKeyword: ostype(key)) }
            let options: NSAppleEventDescriptor.SendOptions = [.waitForReply, .neverInteract,
                                                                .init(rawValue: UInt(kAEDoNotPromptForUserConsent))]
            let reply: Descriptor
            do { reply = try request.sendEvent(options: options, timeout: 2.5) }
            catch { throw failure(code: (error as NSError).code) }
            if let code = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, code != 0 {
                // Music uses "no such object" for currently missing track properties and empty library searches.
                if code == errAENoSuchObject && (eventID == "getd" || eventID == "Srch") { return nil }
                throw failure(code: Int(code))
            }
            return reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        }
    }
}
