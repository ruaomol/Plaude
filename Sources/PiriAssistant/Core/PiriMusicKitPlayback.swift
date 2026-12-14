import Foundation
import MusicKit

/// Plays authorized catalog items in Piri's own native MusicKit player.
@MainActor
final class PiriMusicKitPlayback {
    typealias Receipt = PiriAppleMusicPlayback.Receipt
    typealias Valid = @MainActor () -> Bool
    typealias BeforePlay = @MainActor () async throws -> Void

    enum Failure: LocalizedError {
        case developerRegistration(MusicTokenRequestError)
        case authorization
        case subscription
        case noResults
        case ambiguous([String])
        case didNotStart
        case unsupported(String)
        case busy

        var errorDescription: String? {
            switch self {
            case .developerRegistration(let cause):
                "Plaude 的 MusicKit 开发者令牌获取失败（\(cause.rawValue)）。请确认签名团队已为 Plaude 的 App ID 启用 MusicKit。"
            case .authorization:
                "请允许 Plaude 访问媒体与 Apple Music。"
            case .subscription:
                "当前 Apple 账户的订阅无法播放 Apple Music 曲库。"
            case .noResults:
                "Apple Music 曲库没有找到可播放的匹配项。"
            case .ambiguous(let choices):
                "找到多个匹配项。请确认其中一项。\n" + choices.joined(separator: "\n")
            case .didNotStart:
                "Apple Music 播放未获确认。"
            case .unsupported(let message):
                message
            case .busy:
                "MusicKit 正在处理上一条指令。"
            }
        }
    }

    private struct Selection {
        let queue: ApplicationMusicPlayer.Queue
        let firstTrackID: MusicItemID
    }

    private var isChangingPlayback = false
    private var player: ApplicationMusicPlayer { .shared }

    /// Checks app registration before prompting for access to the user's media.
    func preflight() async throws {
        try Task.checkCancellation()
        do {
            let token = try await MusicDataRequest.tokenProvider.developerToken(options: [])
            guard !token.isEmpty else { throw Failure.developerRegistration(.developerTokenRequestFailed) }
        } catch let error as MusicTokenRequestError {
            throw Failure.developerRegistration(error)
        }
        try Task.checkCancellation()
    }

    func playJapanese(valid: @escaping Valid, beforePlay: @escaping BeforePlay = {}) async throws -> Receipt {
        try await play(valid: valid, beforePlay: beforePlay) {
            let song = try await PiriMusicKitJapanese.select()
            return Selection(queue: ApplicationMusicPlayer.Queue(for: [song]), firstTrackID: song.id)
        }
    }

    func playCatalog(query: PiriAppleMusicPlayback.LibraryQuery, valid: @escaping Valid,
                     beforePlay: @escaping BeforePlay = {}) async throws -> Receipt {
        guard !Self.key(query.term).isEmpty, query.term.count <= 160, (query.artist?.count ?? 0) <= 160 else {
            throw Failure.noResults
        }
        return try await play(valid: valid, beforePlay: beforePlay) {
            try await self.catalogSelection(query)
        }
    }

    func run(_ action: PiriAppleMusicPlayback.Action, valid: @escaping Valid,
             beforePlay: BeforePlay = {}) async throws -> Receipt {
        try ensureValid(valid)
        if case .status = action { return receipt(snapshot()) }
        guard !isChangingPlayback else { throw Failure.busy }
        isChangingPlayback = true
        defer { isChangingPlayback = false }

        let before = snapshot()
        let message: String?
        let confirmed: PiriAppleMusicNowPlaying
        switch action {
        case .status:
            return receipt(before)
        case .play:
            guard let itemID = player.queue.currentEntry?.item?.id ?? player.queue.entries.first?.item?.id else {
                throw Failure.noResults
            }
            try await beforePlay()
            try ensureValid(valid)
            try await player.play()
            confirmed = try await confirmStart(expectedID: itemID, valid: valid)
            message = nil
        case .pause:
            if before.isPlaying { player.pause() }
            confirmed = try await verify(valid: valid) { $0.status != .playing }
            message = confirmed.status == .paused ? "已暂停 Apple Music。" : "Apple Music 没有播放。"
        case .stop:
            player.stop()
            confirmed = try await verify(valid: valid) { $0.status == .stopped }
            message = "已停止 Apple Music。"
        case .next, .previous:
            let isPrevious: Bool
            if case .previous = action { isPrevious = true } else { isPrevious = false }
            let oldEntry = player.queue.currentEntry?.id
            if isPrevious { try await player.skipToPreviousEntry() }
            else { try await player.skipToNextEntry() }
            confirmed = try await verify(valid: valid) { current in
                current.status != .stopped && (self.player.queue.currentEntry?.id != oldEntry
                    || (isPrevious && (current.position ?? 0) + 1 < (before.position ?? 0)))
            }
            message = nil
        case .seek(let seconds):
            guard seconds.isFinite, seconds >= 0, seconds <= 86_400,
                  let trackID = before.trackID, before.status != .stopped else {
                throw Failure.unsupported("请在曲目播放或暂停时提供有效的秒数。")
            }
            if let duration = before.duration, duration > 0, seconds >= duration {
                throw Failure.unsupported("这个位置超出了当前曲目的长度。")
            }
            player.playbackTime = seconds
            confirmed = try await verify(valid: valid) {
                guard $0.trackID == trackID, let position = $0.position else { return false }
                return abs(position - seconds) < 1.5
            }
            message = "已跳到约 \(Int(seconds.rounded())) 秒。"
        case .shuffle(let enabled):
            player.state.shuffleMode = enabled ? .songs : .off
            confirmed = try await verify(valid: valid) { $0.shuffle == enabled }
            message = enabled ? "已开启随机播放。" : "已关闭随机播放。"
        case .repeatMode(let mode):
            player.state.repeatMode = switch mode {
            case .off: MusicPlayer.RepeatMode.none
            case .one: MusicPlayer.RepeatMode.one
            case .all: MusicPlayer.RepeatMode.all
            }
            confirmed = try await verify(valid: valid) { $0.repeatMode == mode }
            message = switch mode {
            case .off: "已关闭循环播放。"
            case .one: "已切换到单曲循环。"
            case .all: "已切换到队列循环。"
            }
        case .volume:
            throw Failure.unsupported("MusicKit 曲库播放使用 Mac 的系统音量。")
        case .favorite:
            throw Failure.unsupported("当前 MusicKit 曲库播放器未提供收藏控制。")
        case .search, .playLibrary, .playLibraryItem:
            throw Failure.unsupported("此操作适用于 Apple Music 资料库。")
        }
        return receipt(confirmed, message: message)
    }

    private func play(valid: Valid, beforePlay: BeforePlay,
                      select: () async throws -> Selection) async throws -> Receipt {
        try ensureValid(valid)
        guard !isChangingPlayback else { throw Failure.busy }
        isChangingPlayback = true
        defer { isChangingPlayback = false }
        try await authorize(valid: valid)
        let selected = try await select()
        try ensureValid(valid)
        try await beforePlay()
        try ensureValid(valid)
        player.queue = selected.queue
        do {
            try await player.play()
            return receipt(try await confirmStart(expectedID: selected.firstTrackID, valid: valid))
        } catch {
            player.stop()
            throw error
        }
    }

    private func authorize(valid: Valid) async throws {
        try await preflight()
        try ensureValid(valid)
        guard Bundle.main.object(forInfoDictionaryKey: "NSAppleMusicUsageDescription") is String else {
            throw Failure.authorization
        }
        let status = MusicAuthorization.currentStatus
        if status == .notDetermined {
            guard await MusicAuthorization.request() == .authorized else { throw Failure.authorization }
        } else if status != .authorized {
            throw Failure.authorization
        }
        try ensureValid(valid)
        do {
            let subscription = try await MusicSubscription.current
            guard subscription.canPlayCatalogContent else { throw Failure.subscription }
        } catch MusicSubscription.Error.permissionDenied, MusicSubscription.Error.privacyAcknowledgementRequired,
                MusicTokenRequestError.userTokenRevoked, MusicTokenRequestError.privacyAcknowledgementRequired {
            throw Failure.authorization
        } catch MusicTokenRequestError.userNotSignedIn {
            throw Failure.subscription
        }
        try ensureValid(valid)
    }

    private func catalogSelection(_ query: PiriAppleMusicPlayback.LibraryQuery) async throws -> Selection {
        let types: [any MusicCatalogSearchable.Type] = switch query.kind {
        case .song: [Song.self]
        case .album: [Album.self]
        case .playlist: [Playlist.self]
        case .artist: [Artist.self]
        }
        let term = [query.term, query.artist].compactMap { $0 }.joined(separator: " ")
        var request = MusicCatalogSearchRequest(term: term, types: types)
        request.limit = 25
        let response = try await request.response()
        switch query.kind {
        case .song:
            let song = try exact(response.songs.filter { $0.playParameters != nil }, query: query) {
                ($0.title, $0.artistName)
            }
            return Selection(queue: ApplicationMusicPlayer.Queue(for: [song]), firstTrackID: song.id)
        case .album:
            let album = try exact(Array(response.albums), query: query) { ($0.title, $0.artistName) }
            let loaded = try await album.with(.tracks, preferredSource: .catalog)
            guard let first = loaded.tracks?.first(where: { $0.playParameters != nil }) else { throw Failure.noResults }
            return Selection(queue: ApplicationMusicPlayer.Queue(album: loaded, startingAt: first), firstTrackID: first.id)
        case .playlist:
            let playlist = try exact(Array(response.playlists), query: query) { ($0.name, $0.curatorName) }
            let loaded = try await playlist.with(.entries, preferredSource: .catalog)
            guard let first = loaded.entries?.first(where: { $0.item?.playParameters != nil }),
                  let id = first.item?.id else { throw Failure.noResults }
            return Selection(queue: ApplicationMusicPlayer.Queue(playlist: loaded, startingAt: first), firstTrackID: id)
        case .artist:
            let artist = try exact(Array(response.artists), query: query) { ($0.name, nil) }
            let loaded = try await artist.with(.topSongs, preferredSource: .catalog)
            let songs = loaded.topSongs?.filter { $0.playParameters != nil } ?? []
            guard let first = songs.first else { throw Failure.noResults }
            return Selection(queue: ApplicationMusicPlayer.Queue(for: songs, startingAt: first), firstTrackID: first.id)
        }
    }

    private func exact<T>(_ values: [T], query: PiriAppleMusicPlayback.LibraryQuery,
                          label: (T) -> (name: String, artist: String?)) throws -> T {
        let requestedName = Self.key(query.term)
        let requestedArtist = query.artist.map(Self.key)
        let matches = values.filter { value in
            let candidate = label(value)
            return Self.key(candidate.name) == requestedName
                && (requestedArtist == nil || candidate.artist.map(Self.key) == requestedArtist)
        }
        if matches.count > 1 {
            throw Failure.ambiguous(matches.prefix(5).map {
                let candidate = label($0)
                return [candidate.name, candidate.artist].compactMap { $0 }.joined(separator: " · ")
            })
        }
        guard let first = matches.first else { throw Failure.noResults }
        return first
    }

    private static func key(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber }
    }

    private func confirmStart(expectedID: MusicItemID, valid: Valid) async throws -> PiriAppleMusicNowPlaying {
        var firstPosition: Double?
        return try await verify(timeout: .seconds(8), valid: valid) { playback in
            guard playback.isPlaying, playback.trackID == expectedID.rawValue,
                  let position = playback.position else {
                firstPosition = nil
                return false
            }
            guard let start = firstPosition else {
                firstPosition = position
                return false
            }
            if position < start { firstPosition = position }
            return position - start >= 0.15
        }
    }

    private func verify(timeout: Duration = .seconds(2), valid: Valid,
                        meets: (PiriAppleMusicNowPlaying) -> Bool) async throws -> PiriAppleMusicNowPlaying {
        let deadline = ContinuousClock.now + timeout
        repeat {
            try ensureValid(valid)
            let observation = snapshot()
            if meets(observation) { return observation }
            try await Task.sleep(for: .milliseconds(75))
        } while ContinuousClock.now < deadline
        throw Failure.didNotStart
    }

    private func ensureValid(_ valid: Valid) throws {
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
    }

    private func snapshot() -> PiriAppleMusicNowPlaying {
        let status: PiriAppleMusicNowPlaying.Status = switch player.state.playbackStatus {
        case .playing: .playing
        case .paused, .interrupted, .seekingBackward, .seekingForward: .paused
        default: .stopped
        }
        let entry = player.queue.currentEntry
        var state = PiriAppleMusicNowPlaying(status: status, title: entry?.title, artist: entry?.subtitle,
                                                trackID: entry?.item?.id.rawValue)
        switch entry?.item {
        case .song(let song):
            state.title = song.title
            state.artist = song.artistName
            state.album = song.albumTitle
            state.duration = song.duration
            state.artwork = song.artwork?.url(width: 192, height: 192)?.absoluteString
            state.itemLink = song.url?.absoluteString
        case .musicVideo(let video):
            state.title = video.title
            state.artist = video.artistName
            state.duration = video.duration
            state.artwork = video.artwork?.url(width: 192, height: 192)?.absoluteString
            state.itemLink = video.url?.absoluteString
        default: break
        }
        let time = player.playbackTime
        state.position = entry != nil && time.isFinite && time >= 0 ? time : nil
        state.shuffle = player.state.shuffleMode.map { $0 == .songs }
        state.repeatMode = player.state.repeatMode.map {
            switch $0 {
            case .none: .off
            case .one: .one
            case .all: .all
            @unknown default: .off
            }
        }
        return state
    }

    private func receipt(_ state: PiriAppleMusicNowPlaying, message: String? = nil) -> Receipt {
        if let message { return Receipt(state: state, message: message) }
        let title = [state.title, state.artist].compactMap { $0 }.joined(separator: " · ")
        let description = switch state.status {
        case .playing: title.isEmpty ? "Apple Music 正在播放。" : "正在播放「\(title)」。"
        case .paused: title.isEmpty ? "Apple Music 已暂停。" : "「\(title)」已暂停。"
        case .stopped: "Apple Music 没有播放。"
        }
        return Receipt(state: state, message: description)
    }
}
