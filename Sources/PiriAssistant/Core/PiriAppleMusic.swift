import Combine
import CoreFoundation
import Foundation
import OSLog
import Security

/// Keeps controls on the player that owns the current Apple Music queue.
@MainActor
final class PiriAppleMusic: ObservableObject {
    struct ConfirmedAction: Equatable, Sendable {
        let command: String
        let title: String
        let symbol: String
    }

    private static let log = Logger(subsystem: "local.piri.assistant", category: "AppleMusic")
    @Published private(set) var state: PiriAppleMusicNowPlaying?
    @Published private(set) var isBusy = false
    @Published private(set) var controlMessage: String?
    @Published private(set) var lastConfirmedAction: ConfirmedAction?
    private(set) var lastCommandUsedPlayer = false

    private enum Player: String { case musicApp, musicKit, web }

    private let playback = PiriAppleMusicPlayback.shared
    private let musicKit = PiriMusicKitPlayback()
    private let webPlayback = PiriAppleMusicWebPlayback()
    private let catalog = PiriAppleMusicCatalog()
    private let waiting: PiriOperationFeedback?
    private var playbackWait: PiriOperationFeedback.Ticket?
    private var supportsNativeCatalog = PiriAppleMusic.hasTeamSignature()
    private var catalogChoices: [URL: PiriAppleMusicCatalog.Item] = [:]
    private var player = Player.musicApp

    init(waiting: PiriOperationFeedback? = nil) {
        self.waiting = waiting
    }

    func prewarmCatalogIfPreviouslyAuthorized() {
        guard !supportsNativeCatalog else { return }
        webPlayback.prewarmIfPreviouslyAuthorized()
    }

    func waitForCatalogPrewarm() async -> Bool {
        await webPlayback.waitForPrewarm()
    }

    func handle(_ args: [String: Any], showsMusicSignIn: Bool = true, owner: UUID? = nil,
                valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        guard valid(), !Task.isCancelled else { return .init(text: "本次请求已结束。", ok: false) }
        guard !isBusy else { return .init(text: "Apple Music 正在处理上一条指令。", ok: false) }
        isBusy = true
        controlMessage = nil
        lastCommandUsedPlayer = false
        let previous = state
        defer {
            waiting?.finish(playbackWait)
            playbackWait = nil
            webPlayback.onMediaStart = nil
            if lastCommandUsedPlayer, valid(), !Task.isCancelled, let command = args["action"] as? String, let state {
                lastConfirmedAction = Self.describe(command, after: state, previous: previous, args: args)
            }
            isBusy = false
        }
        do {
            guard let command = args["action"] as? String else { throw Failure("请指定 Apple Music 操作。") }
            if previous?.isPlaying != true, ["play", "play_japanese", "play_item", "resume"].contains(command) {
                playbackWait = waiting?.begin(owner: owner, valid: valid)
                if playbackWait != nil {
                    webPlayback.onMediaStart = { [weak self] in self?.endWaitForPlayback() }
                }
            }
            if Self.transport(command) != nil || ["play", "play_japanese", "search", "play_item", "open_link", "volume", "seek", "shuffle", "favorite", "repeat"].contains(command) {
                Self.log.info("Apple Music request: \(command, privacy: .public)")
            }
            if let action = Self.transport(command) {
                return try await send(action, valid: valid)
            }
            switch command {
            case "play_japanese":
                return try await playFromCatalog(valid: valid) {
                    try await musicKit.playJapanese(valid: valid) { [self] in
                        await pausePreviousPlayback(switchingTo: .musicKit, valid: valid)
                        endWaitForPlayback()
                    }
                } web: {
                    try await webPlayback.playJapanese(valid: valid, showsSignIn: showsMusicSignIn)
                }
            case "play", "search":
                return try await musicRequest(command, args: args, showsMusicSignIn: showsMusicSignIn, valid: valid)
            case "play_item":
                guard let id = Self.text(args["id"]) else { throw Failure("请使用资料库返回的条目编号。") }
                let catalogID = id.hasPrefix("catalog:") ? String(id.dropFirst("catalog:".count)) : id
                if let item = catalogChoices.values.first(where: {
                    $0.id == catalogID || $0.id.split(separator: ":", maxSplits: 1).last.map(String.init) == catalogID
                }) {
                    var target = ["query": item.title, "kind": item.kind.rawValue, "scope": "catalog"]
                    target["artist"] = item.artist
                    return try await musicRequest("play", args: target, showsMusicSignIn: showsMusicSignIn, valid: valid)
                }
                return try await send(.playLibraryItem(id), in: .musicApp, valid: valid)
            case "open_link":
                guard let raw = Self.text(args["url"]), let link = URL(string: raw) else {
                    throw Failure("请提供 Apple Music 条目链接。")
                }
                if let canonical = PiriAppleMusicCatalog.itemURL(link), let item = catalogChoices[canonical] {
                    try await catalog.open(item, activates: true, valid: valid)
                } else {
                    try await catalog.openLink(link, activates: true, valid: valid)
                }
                return .init(text: "已在「音乐」中打开 Apple Music 条目页。")
            case "volume":
                guard let value = Self.number(args["value"]), let level = Int(exactly: value), (0...100).contains(level) else {
                    throw Failure("Apple Music 音量需要 0 到 100 的整数。")
                }
                return try await send(.volume(level), valid: valid)
            case "seek":
                guard let seconds = Self.number(args["seconds"]) else { throw Failure("请提供播放位置的秒数。") }
                return try await send(.seek(seconds), valid: valid)
            case "shuffle", "favorite":
                guard let number = args["enabled"] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                    throw Failure("请指定开启还是关闭。")
                }
                return try await send(command == "shuffle" ? .shuffle(number.boolValue) : .favorite(number.boolValue),
                                      valid: valid)
            case "repeat":
                guard let raw = Self.text(args["mode"]), let mode = PiriAppleMusicPlayback.RepeatMode(rawValue: raw) else {
                    throw Failure("请选择关闭、单曲循环或列表循环。")
                }
                return try await send(.repeatMode(mode), valid: valid)
            default:
                throw Failure("Apple Music 未启用该操作。")
            }
        } catch {
            if error is CancellationError {
                Self.log.info("Apple Music request cancelled before completion")
            } else {
                Self.log.error("Apple Music request failed: \(Self.errorKind(error), privacy: .public)")
            }
            return Self.failure(error)
        }
    }

    /// Short transport commands run without waiting for a model round trip.
    func quick(_ command: String, language: String, owner: UUID? = nil,
               valid: @escaping @MainActor () -> Bool) async -> (text: String, playbackConfirmed: Bool) {
        let result = await handle(["action": command], owner: owner, valid: valid)
        return (spokenQuickResponse(result, for: command, language: language), result.ok && lastCommandUsedPlayer)
    }

    private func spokenQuickResponse(_ result: PiToolResult, for command: String, language: String) -> String {
        guard language == "en" || language == "ja" else { return result.text }
        let english = language == "en"
        if !result.ok {
            if result.text.contains("登录 Apple Music") {
                return english ? "Sign in to the Apple Music player first."
                    : "先に Apple Music プレーヤーにサインインしてください。"
            }
            if result.text.contains("MusicKit") {
                return english ? "This Plaude build needs MusicKit registration to play from the Apple Music catalog."
                    : "Apple Music の楽曲を再生するには、Plaude の MusicKit 登録が必要です。"
            }
            if result.text.contains("自动化") {
                return english ? "Allow Plaude to control Music in System Settings under Automation."
                    : "システム設定の「オートメーション」で Plaude にミュージックの操作を許可してください。"
            }
            return english ? "Apple Music couldn’t complete that action."
                : "Apple Music で操作を完了できませんでした。"
        }
        switch command {
        case "pause": return english ? "Apple Music is paused." : "Apple Music を一時停止しました。"
        case "stop": return english ? "Apple Music has stopped." : "Apple Music を停止しました。"
        default:
            guard let state, let title = state.title, state.status != .stopped else {
                return english ? "Nothing is playing in Apple Music." : "Apple Music では何も再生されていません。"
            }
            if let artist = state.artist {
                return english ? "“\(title)” by \(artist)." : "\(artist) の「\(title)」です。"
            }
            return english ? "The track is “\(title)”." : "「\(title)」です。"
        }
    }

    func control(_ action: String) async {
        await performControl(["action": action])
    }

    func seek(to position: Double) async {
        await performControl(["action": "seek", "seconds": position])
    }

    private func performControl(_ args: [String: Any]) async {
        let result = await handle(args, valid: { true })
        if !result.ok { controlMessage = result.text }
    }

    private static func describe(_ command: String, after state: PiriAppleMusicNowPlaying,
                                 previous: PiriAppleMusicNowPlaying?, args: [String: Any]) -> ConfirmedAction {
        let detail: (String, String) = switch command {
        case "play_japanese": ("已播放日语歌", "play.fill")
        case "play", "play_item": ("已开始播放", "play.fill")
        case "resume": ("已继续播放", "play.fill")
        case "pause": ("已暂停", "pause.fill")
        case "stop": ("已停止", "stop.fill")
        case "next": ("已切到下一首", "forward.end.fill")
        case "previous" where state.trackID != nil && state.trackID == previous?.trackID:
            ("已返回曲首", "backward.end.fill")
        case "previous": ("已切到上一首", "backward.end.fill")
        case "volume": (state.volume.map { "音量 \($0)%" } ?? "已调整音量", "speaker.wave.2")
        case "seek": ("已调整进度", "clock.arrow.circlepath")
        case "shuffle": (state.shuffle == true ? "已开启随机播放" : "已关闭随机播放", "shuffle")
        case "repeat": switch state.repeatMode {
            case .one?: ("已开启单曲循环", "repeat.1")
            case .all?: ("已开启列表循环", "repeat")
            default: ("已关闭循环播放", "repeat")
        }
        case "favorite": (args["enabled"] as? Bool == true ? "已收藏" : "已取消收藏", "star")
        default: switch state.status {
            case .playing: ("正在播放", "play.fill")
            case .paused: ("已暂停", "pause.fill")
            case .stopped: ("当前无播放", "stop.fill")
        }
        }
        return .init(command: command, title: detail.0, symbol: detail.1)
    }

    func refresh() async {
        guard state != nil, !isBusy else { return }
        let revision = state
        let source = player
        let updated: PiriAppleMusicPlayback.Receipt?
        switch source {
        case .musicApp: updated = try? await playback.run(.status, allowPrompt: false)
        case .musicKit: updated = try? await musicKit.run(.status, valid: { !Task.isCancelled })
        case .web: updated = try? await webPlayback.run(.status, valid: { !Task.isCancelled })
        }
        guard let updated, !isBusy, player == source, state == revision else { return }
        if let state = updated.state { self.state = state }
    }

    private func send(_ action: PiriAppleMusicPlayback.Action,
                      in requestedPlayer: Player? = nil,
                      valid: @escaping @MainActor () -> Bool) async throws -> PiToolResult {
        let source = requestedPlayer ?? player
        let receipt: PiriAppleMusicPlayback.Receipt
        switch source {
        case .musicApp:
            receipt = try await playback.run(action, beforePlay: { [weak self] in self?.endWaitForPlayback() }, valid: valid)
        case .musicKit:
            receipt = try await musicKit.run(action, valid: valid) { [weak self] in self?.endWaitForPlayback() }
        case .web: receipt = try await webPlayback.run(action, valid: valid)
        }
        if receipt.state?.isPlaying == true {
            await pausePreviousPlayback(switchingTo: source, valid: valid)
        }
        return record(receipt, from: source)
    }

    private func endWaitForPlayback() {
        waiting?.handOffToPlayback(playbackWait)
        playbackWait = nil
    }

    private func record(_ result: PiriAppleMusicPlayback.Receipt, from source: Player) -> PiToolResult {
        if let state = result.state {
            player = source
            self.state = state
            lastCommandUsedPlayer = true
            Self.log.info("Apple Music state confirmed: \(source.rawValue, privacy: .public) \(state.status.rawValue, privacy: .public)")
        }
        if !result.matches.isEmpty {
            let choices = result.matches.prefix(5).map { "\($0.label) [\($0.id)]" }.joined(separator: "\n")
            return .init(text: "Apple Music 资料库结果\n" + choices)
        }
        return .init(text: result.message)
    }

    private func playFromCatalog(valid: @escaping @MainActor () -> Bool,
                                 native: () async throws -> PiriAppleMusicPlayback.Receipt,
                                 web: () async throws -> PiriAppleMusicPlayback.Receipt) async throws -> PiToolResult {
        if supportsNativeCatalog {
            do {
                return record(try await native(), from: .musicKit)
            } catch PiriMusicKitPlayback.Failure.developerRegistration(let cause) {
                if cause == .permissionDenied { supportsNativeCatalog = false }
                Self.log.info("Apple Music is falling back after native developer registration failed")
            }
        }
        Self.log.info("Apple Music is using signed-in web catalog transport")
        let receipt = try await web()
        await pausePreviousPlayback(switchingTo: .web, valid: valid)
        return record(receipt, from: .web)
    }

    private func pausePreviousPlayback(switchingTo destination: Player, valid: @escaping @MainActor () -> Bool) async {
        guard player != destination, let state, state.isPlaying, let trackID = state.trackID else { return }
        switch player {
        case .musicApp:
            if let current = try? await playback.run(.status, allowPrompt: false, valid: valid),
               current.state?.trackID == trackID, current.state?.isPlaying == true {
                _ = try? await playback.run(.pause, allowPrompt: false, valid: valid)
            }
        case .musicKit:
            _ = try? await musicKit.run(.pause, valid: valid)
        case .web:
            if let current = try? await webPlayback.run(.status, valid: valid),
               current.state?.trackID == trackID, current.state?.isPlaying == true {
                _ = try? await webPlayback.run(.pause, valid: valid)
            }
        }
    }

    private func musicRequest(_ command: String, args: [String: Any], showsMusicSignIn: Bool,
                              valid: @escaping @MainActor () -> Bool) async throws -> PiToolResult {
        let query = Self.text(args["query"])
        if command == "play", query == nil {
            return try await playUnspecified(showsMusicSignIn: showsMusicSignIn, valid: valid)
        }
        guard let query else { throw Failure("请提供歌名、专辑、歌手或歌单。") }
        let kindName = Self.text(args["kind"]) ?? "song"
        guard let kind = PiriAppleMusicPlayback.Kind(rawValue: kindName),
              let catalogKind = PiriAppleMusicCatalog.Kind(rawValue: kindName) else {
            throw Failure("请选择歌曲、专辑、歌手或歌单。")
        }
        let artist = Self.text(args["artist"])
        let libraryQuery = PiriAppleMusicPlayback.LibraryQuery(term: query, kind: kind, artist: artist)
        let scope = Self.text(args["scope"]) ?? "auto"
        guard ["auto", "library", "catalog"].contains(scope) else { throw Failure("请选择资料库或 Apple Music 目录。") }
        let keepCatalogPlayer = command == "play" && scope == "auto" && state?.isPlaying == true && player != .musicApp
        if scope != "catalog", !keepCatalogPlayer {
            do {
                return try await send(command == "play" ? .playLibrary(libraryQuery) : .search(libraryQuery),
                                      in: .musicApp, valid: valid)
            } catch let error as PiriAppleMusicPlayback.Failure {
                if case .ambiguous(let items) = error {
                    let choices = items.prefix(5).map { "\($0.label) [\($0.id)]" }.joined(separator: "\n")
                    return .init(text: "资料库有多个同名结果。请确认其中一项。\n" + choices, ok: false)
                }
                guard scope == "auto", error.allowsWebPlayback,
                      command == "play" || kind != .playlist else { throw error }
            }
        }
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        if command == "play" {
            return try await playFromCatalog(valid: valid) {
                try await musicKit.playCatalog(query: libraryQuery, valid: valid) { [self] in
                    await pausePreviousPlayback(switchingTo: .musicKit, valid: valid)
                    endWaitForPlayback()
                }
            } web: {
                try await webPlayback.playCatalog(libraryQuery, valid: valid, showsSignIn: showsMusicSignIn)
            }
        }
        let lookupQuery = kind == .artist && PiriAppleMusicWebCatalog.verifiedArtistID(for: query) != nil ? "Hikaru Utada" : query
        let lookupArtist = PiriAppleMusicWebCatalog.verifiedArtistID(for: artist) != nil ? "Hikaru Utada" : artist
        let items = try await catalog.search(lookupQuery, kind: catalogKind, artist: lookupArtist,
                                             storefront: Self.text(args["storefront"]))
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        guard !items.isEmpty else { throw Failure("Apple Music 目录没有返回匹配项。") }
        catalogChoices = Dictionary(uniqueKeysWithValues: items.map { ($0.url, $0) })
        let exact = items.filter { Self.key($0.title) == Self.key(lookupQuery) }
        let options = (exact.isEmpty ? items : exact).prefix(5).map { "\($0.displayName) [catalog:\($0.id)] \($0.url.absoluteString)" }
        return .init(text: (["Apple Music 目录结果"] + options).joined(separator: "\n"))
    }

    private func playUnspecified(showsMusicSignIn: Bool,
                                 valid: @escaping @MainActor () -> Bool) async throws -> PiToolResult {
        if state?.trackID != nil || supportsNativeCatalog {
            do {
                return try await send(.play, valid: valid)
            } catch let error as PiriAppleMusicPlayback.Failure where error.allowsWebPlayback {
                // A running library player can disappear between commands.
            } catch PiriAppleMusicWebSession.Failure.emptyQueue {
                // A reloaded web player may no longer have its previous queue.
            }
        } else if let existing = try? await playback.run(.status, allowPrompt: false, valid: valid),
                  existing.state?.trackID != nil {
            return try await send(.play, in: .musicApp, valid: valid)
        }
        let receipt = try await webPlayback.playAvailable(valid: valid, showsSignIn: showsMusicSignIn)
        await pausePreviousPlayback(switchingTo: .web, valid: valid)
        return record(receipt, from: .web)
    }

    private static func hasTeamSignature() -> Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var raw: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &raw) == errSecSuccess,
              let team = (raw as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String else { return false }
        return !team.isEmpty
    }

    private static func errorKind(_ error: Error) -> String {
        if let failure = error as? PiriAppleMusicWebSession.Failure { return failure.logName }
        if let failure = error as? PiriAppleMusicWebCatalog.Failure { return failure.logName }
        return String(describing: type(of: error))
    }

    private static func transport(_ action: String) -> PiriAppleMusicPlayback.Action? {
        switch action {
        case "status": .status
        case "resume": .play
        case "pause": .pause
        case "stop": .stop
        case "next": .next
        case "previous": .previous
        default: nil
        }
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    private static func text(_ value: Any?) -> String? {
        let trimmed = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    private static func key(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func failure(_ error: Error) -> PiToolResult {
        .init(text: error is CancellationError ? "本次请求已结束。" : error.localizedDescription, ok: false)
    }

    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

private extension PiriAppleMusicPlayback.Failure {
    var allowsWebPlayback: Bool {
        switch self {
        case .notRunning, .applicationMissing, .authorization, .foregroundPermissionRequired, .unconfirmed:
            return true
        default:
            return allowsCatalogFallback
        }
    }
}
