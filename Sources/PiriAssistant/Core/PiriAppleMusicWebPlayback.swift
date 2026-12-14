import Foundation
import OSLog

@MainActor
final class PiriAppleMusicWebPlayback {
    private static let log = Logger(subsystem: "local.piri.assistant", category: "AppleMusicWeb")
    private struct Capabilities: Decodable {
        let authorized: Bool
        let playbackSupported: Bool
    }

    private struct CachedJapanese {
        let editorial: PiriAppleMusicWebCatalog.Editorial
        let expires: ContinuousClock.Instant
        let generation: Int

        var songs: [PiriAppleMusicWebCatalog.Song] { editorial.songs }
    }

    private struct StandbyStatus: Decodable {
        let standbyPrepared: Bool
    }

    typealias Valid = @MainActor () -> Bool
    typealias Receipt = PiriAppleMusicPlayback.Receipt

    private let session = PiriAppleMusicWebSession.shared
    var onMediaStart: (@MainActor () -> Void)?
    private var warmupTask: Task<Bool, Never>?
    private var standbyTask: Task<Bool, Never>?
    private var japaneseTask: Task<CachedJapanese, Error>?
    private var japaneseCache: CachedJapanese?
    private var hasForegroundRequest = false

    func prewarmIfPreviouslyAuthorized() {
        guard session.wasPreviouslyAuthorized, warmupTask == nil, !hasForegroundRequest else { return }
        warmupTask = Task(priority: .utility) { [weak self] in
            guard let self else { return false }
            do {
                try await prepare(valid: { true }, showsSignIn: false)
                let songs = try await japaneseSongs(valid: { true })
                guard !hasForegroundRequest else { return false }
                let task = Task { [session] in
                    do {
                        let data = try await session.execute(.prepareJapaneseQueue(songs.map(\.id)))
                        return try JSONDecoder().decode(StandbyStatus.self, from: data).standbyPrepared
                    } catch {
                        return false
                    }
                }
                standbyTask = task
                let prepared = await task.value
                standbyTask = nil
                return prepared
            } catch {
                return false
            }
        }
    }

    func waitForPrewarm() async -> Bool {
        await warmupTask?.value ?? false
    }

    func playJapanese(valid: @escaping Valid, showsSignIn: Bool) async throws -> Receipt {
        try await prepareForeground(valid: valid, showsSignIn: showsSignIn)
        let songs = try await japaneseSongs(valid: valid)
        return try await play(.init(japaneseSongs: songs), requireDifferentPlayingTrack: true, valid: valid)
    }

    func playCatalog(_ query: PiriAppleMusicPlayback.LibraryQuery, valid: @escaping Valid,
                     showsSignIn: Bool) async throws -> Receipt {
        try await prepareForeground(valid: valid, showsSignIn: showsSignIn)
        let current = query.kind == .artist ? try await snapshot(.snapshot, valid: valid) : nil
        let previousID = current?.isPlaying == true ? current?.trackID : nil
        let selection = try await PiriAppleMusicWebCatalog.selection(for: query, in: session,
                                                                    excludingPlayingTrack: previousID, valid: valid)
        return try await play(selection, requireDifferentPlayingTrack: previousID != nil,
                              expectedArtist: query.kind == .artist ? query.term : nil, valid: valid)
    }

    func playAvailable(valid: @escaping Valid, showsSignIn: Bool) async throws -> Receipt {
        try await prepareForeground(valid: valid, showsSignIn: showsSignIn)
        do {
            return try await run(.play, valid: valid)
        } catch PiriAppleMusicWebSession.Failure.emptyQueue {
            let selection = try await PiriAppleMusicWebCatalog.featured(in: session, valid: valid)
            return try await play(selection, valid: valid)
        }
    }

    func run(_ action: PiriAppleMusicPlayback.Action, valid: @escaping Valid) async throws -> Receipt {
        let command: PiriAppleMusicWebSession.Command
        switch action {
        case .status: command = .snapshot
        case .play: command = .play
        case .pause: command = .pause
        case .stop: command = .stop
        case .next: command = .next
        case .previous: command = .previous
        case .seek(let position): command = .seek(position)
        case .volume(let volume): command = .volume(Double(volume) / 100)
        case .shuffle(let enabled): command = .shuffle(enabled)
        case .repeatMode(let mode):
            let setting: Int
            switch mode {
            case .off: setting = 0
            case .one: setting = 1
            case .all: setting = 2
            }
            command = .repeatMode(setting)
        default: throw PiriAppleMusicWebSession.Failure.unsupported
        }
        let before: PiriAppleMusicNowPlaying?
        switch action {
        case .next, .previous, .seek: before = try await snapshot(.snapshot, valid: valid)
        default: before = nil
        }
        if case .seek(let position) = action, let duration = before?.duration, duration > 0, position >= duration {
            throw PiriAppleMusicPlayback.Failure.invalidRequest("这个播放位置超出了当前歌曲的长度。")
        }
        let state = try await snapshot(command, valid: valid)
        if case .status = action { return Self.receipt(state) }
        if case .play = action { return Self.receipt(try await confirmProgress(from: state, songs: [:], valid: valid)) }
        let confirmed = try await verifyControl(from: state, valid: valid) { current in
            switch action {
            case .pause: current.status != .playing
            case .stop: current.status == .stopped || (current.status == .paused && (current.position ?? 0) <= 0.5)
            case .next: current.trackID != nil && current.trackID != before?.trackID
            case .previous: current.trackID != nil && (current.trackID != before?.trackID ||
                (current.position ?? 0) + 1 < (before?.position ?? 0))
            case .seek(let position): current.trackID == before?.trackID &&
                current.position.map { abs($0 - position) <= 1.5 } == true
            case .volume(let value): current.volume == value
            case .shuffle(let enabled): current.shuffle == enabled
            case .repeatMode(let mode): current.repeatMode == mode
            default: true
            }
        }
        if case .stop = action { return .init(state: confirmed, message: "Apple Music 已停止。") }
        if before?.isPlaying == true {
            switch action {
            case .next, .previous:
                return Self.receipt(try await confirmProgress(from: confirmed, songs: [:], valid: valid))
            default:
                break
            }
        }
        return Self.receipt(confirmed)
    }

    private func prepareForeground(valid: @escaping Valid, showsSignIn: Bool) async throws {
        hasForegroundRequest = true
        // A fire-and-forget queue setup may already have started. The normal request
        // can share its result, but must not race it with a second queue mutation.
        _ = await standbyTask?.value
        try await prepare(valid: valid, showsSignIn: showsSignIn)
    }

    private func prepare(valid: @escaping Valid, showsSignIn: Bool) async throws {
        let data = try await session.execute(.capabilities, valid: valid)
        let capabilities = try JSONDecoder().decode(Capabilities.self, from: data)
        guard capabilities.playbackSupported else { throw PiriAppleMusicWebSession.Failure.unsupported }
        guard capabilities.authorized else {
            session.noteSignOut()
            if showsSignIn { session.showSignIn() }
            throw PiriAppleMusicWebSession.Failure.signInRequired
        }
        session.noteAuthorization()
    }

    private func japaneseSongs(valid: @escaping Valid) async throws -> [PiriAppleMusicWebCatalog.Song] {
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        if let cached = japaneseCache, cached.expires > .now, cached.generation == session.catalogGeneration {
            Self.log.info("Apple Music reused recently verified Japanese catalog songs")
            return cached.songs
        }
        let cached: CachedJapanese
        if let japaneseTask {
            cached = try await japaneseTask.value
        } else {
            let generation = session.catalogGeneration
            let preferred = japaneseCache.flatMap { $0.generation == generation ? $0.editorial : nil }
            let task = Task { [session] in
                let cohort = try await PiriAppleMusicWebCatalog.japaneseCohort(in: session, preferred: preferred, valid: { true })
                guard generation == session.catalogGeneration else { throw PiriAppleMusicWebSession.Failure.unavailable }
                Self.log.info("Apple Music verified Japanese catalog songs in \(cohort.elapsedMilliseconds, privacy: .public) ms; reusedEditorial=\(cohort.usedEditorialCache, privacy: .public)")
                let verified = PiriAppleMusicWebCatalog.Editorial(storefront: cohort.storefront, songs: cohort.songs)
                return CachedJapanese(editorial: verified, expires: .now.advanced(by: .seconds(75)), generation: generation)
            }
            japaneseTask = task
            defer { japaneseTask = nil }
            cached = try await task.value
            japaneseCache = cached
        }
        try Task.checkCancellation()
        guard valid(), cached.generation == session.catalogGeneration else { throw CancellationError() }
        return cached.songs
    }

    private func play(_ selection: PiriAppleMusicWebCatalog.Selection, requireDifferentPlayingTrack: Bool = false,
                      expectedArtist: String? = nil,
                      valid: @escaping Valid) async throws -> Receipt {
        let songs = Dictionary(selection.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let before = try await snapshot(.snapshot, valid: valid)
        let alreadyPlaying = before.isPlaying ? before.trackID : nil
        Self.log.info("Apple Music catalog selection resolved; starting playback")
        do {
            let initial = try await snapshot(selection.command, valid: valid)
            return Self.receipt(try await confirmProgress(from: initial, songs: songs,
                                                         excluding: requireDifferentPlayingTrack ? alreadyPlaying : nil,
                                                         expectedArtist: expectedArtist, valid: valid))
        } catch {
            await Task { @MainActor in await stopUnconfirmed(ids: Set(songs.keys), preserving: alreadyPlaying) }.value
            throw error
        }
    }

    private func confirmProgress(from initial: PiriAppleMusicNowPlaying,
                                 songs: [String: PiriAppleMusicWebCatalog.Song],
                                 excluding previousID: String? = nil,
                                 expectedArtist: String? = nil,
                                 valid: @escaping Valid) async throws -> PiriAppleMusicNowPlaying {
        let start = ContinuousClock.now
        let deadline = start + .seconds(6)
        var baseline: (id: String, position: Double)?
        var sample = initial
        while true {
            try Task.checkCancellation()
            guard valid() else { throw CancellationError() }
            let matchesArtist = expectedArtist.map {
                PiriAppleMusicWebCatalog.matchesLeadPerformer(sample.artist, expected: $0)
            } ?? true
            if sample.isPlaying, let id = sample.trackID, id != previousID,
               let position = sample.position, position.isFinite,
               let duration = sample.duration, duration.isFinite, duration > 0,
               matchesArtist,
               songs.isEmpty || songs[id].map({ duration >= max(0.1, ($0.duration ?? 60) - 2) }) == true {
                if let baseline, baseline.id == id, position - baseline.position >= 0.15 {
                    let elapsed = start.duration(to: .now).components
                    let milliseconds = elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000
                    Self.log.info("Apple Music media clock is advancing after \(milliseconds, privacy: .public) ms")
                    return sample
                }
                if baseline?.id != id || (baseline?.position ?? position) > position { baseline = (id, position) }
            } else {
                baseline = nil
            }
            guard ContinuousClock.now < deadline else {
                if !matchesArtist, sample.isPlaying, let id = sample.trackID, songs[id] != nil {
                    Self.log.error("Apple Music selected-track performer was not confirmed by the web player")
                    throw PiriAppleMusicWebCatalog.Failure.artistMismatch
                }
                Self.log.error("Apple Music media clock did not advance; state=\(sample.status.rawValue, privacy: .public)")
                throw PiriAppleMusicWebSession.Failure.didNotStart
            }
            try await Task.sleep(for: .milliseconds(120))
            sample = try await snapshot(.snapshot, valid: valid)
        }
    }

    private func verifyControl(from initial: PiriAppleMusicNowPlaying, valid: @escaping Valid,
                               matches: (PiriAppleMusicNowPlaying) -> Bool) async throws -> PiriAppleMusicNowPlaying {
        let deadline = ContinuousClock.now + .seconds(2)
        var sample = initial
        while !matches(sample), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(125))
            sample = try await snapshot(.snapshot, valid: valid)
        }
        guard matches(sample) else { throw PiriAppleMusicWebSession.Failure.controlUnconfirmed }
        return sample
    }

    private func stopUnconfirmed(ids: Set<String>, preserving previous: String?) async {
        if let state = try? await snapshot(.snapshot, valid: { true }),
           let id = state.trackID, ids.contains(id), id != previous, state.isPlaying {
            _ = try? await snapshot(.stop, valid: { true })
        }
    }

    private func snapshot(_ command: PiriAppleMusicWebSession.Command, valid: @escaping Valid) async throws -> PiriAppleMusicNowPlaying {
        let feedback = command.startsMedia ? onMediaStart : nil
        let data = try await session.execute(command, onMediaStart: feedback, valid: valid)
        let state = try JSONDecoder().decode(PiriAppleMusicNowPlaying.self, from: data)
        if state.isPlaying { feedback?() }
        return state
    }

    private static func receipt(_ state: PiriAppleMusicNowPlaying) -> Receipt {
        let track = [state.title, state.artist].compactMap { $0 }.joined(separator: " · ")
        let message: String
        switch state.status {
        case .playing: message = state.volume == 0 ? "正在播放 \(track)，当前音量为 0。" : "正在播放 \(track)"
        case .paused: message = "已暂停 \(track)"
        case .stopped: message = "Apple Music 已停止。"
        }
        return .init(state: state, message: message)
    }
}
