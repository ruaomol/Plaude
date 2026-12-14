import Foundation

/// Schedules calm, non-anxious waiting cues for long-running thinking or desktop operations.
/// Fast turns stay completely silent; longer work breathes softly at a relaxed cadence.
@MainActor
final class PiriOperationFeedback {
    enum Kind: String, Sendable {
        case thinking
        case operation
    }

    static let shared: PiriOperationFeedback = {
        let sound = PiriWaitingCueSound()
        return PiriOperationFeedback(
            firstDelay: .milliseconds(1350),
            thinkingDelay: .milliseconds(1750),
            repeatInterval: .milliseconds(4400),
            maxBreaths: 3,
            volume: {
                let settings = PiriSettings.shared
                return (settings.playSounds && settings.playWaitingSounds) ? settings.cueVolume : 0
            },
            playCue: { kind, volume, scale in
                sound.play(kind: kind, volume: volume, scale: scale)
            },
            stop: sound.stop
        )
    }()

    typealias Ticket = UUID

    private struct Request {
        let owner: UUID?
        let kind: Kind
        let valid: () -> Bool
    }

    private struct AckKey: Hashable {
        let owner: UUID
        let kind: Kind
    }

    private let firstDelay: Duration
    private let thinkingDelay: Duration
    private let repeatInterval: Duration?
    private let maxBreaths: Int
    private let volume: () -> Double
    private let playCue: (Kind, Double, Double) -> Void
    private let stop: () -> Void
    private var pending: [Ticket: Request] = [:]
    private var acknowledgedKeys: Set<AckKey> = []
    private var task: Task<Void, Never>?

    /// Backwards-compatible initializer used by automated tests (single acknowledgement).
    convenience init(firstDelay: Duration = .milliseconds(1500),
                     volume: @escaping () -> Double,
                     play: @escaping (Double) -> Void,
                     stop: @escaping () -> Void) {
        self.init(
            firstDelay: firstDelay,
            thinkingDelay: firstDelay,
            repeatInterval: nil,
            maxBreaths: 1,
            volume: volume,
            playCue: { _, setting, _ in play(setting) },
            stop: stop
        )
    }

    init(firstDelay: Duration = .milliseconds(1350),
         thinkingDelay: Duration = .milliseconds(1750),
         repeatInterval: Duration? = .milliseconds(4400),
         maxBreaths: Int = 3,
         volume: @escaping () -> Double,
         playCue: @escaping (Kind, Double, Double) -> Void,
         stop: @escaping () -> Void) {
        self.firstDelay = firstDelay
        self.thinkingDelay = thinkingDelay
        self.repeatInterval = repeatInterval
        self.maxBreaths = max(1, maxBreaths)
        self.volume = volume
        self.playCue = playCue
        self.stop = stop
    }

    func begin(owner: UUID? = nil, kind: Kind = .operation, valid: @escaping () -> Bool) -> Ticket? {
        guard valid(), volume() > 0 else { return nil }
        // Sequential quick operations of the same kind in one turn share one acknowledgement,
        // while moving from thinking into a slow tool operation can still breathe gently.
        if let owner, acknowledgedKeys.contains(AckKey(owner: owner, kind: kind)) { return nil }
        let ticket = Ticket()
        let beginSequence = pending.isEmpty
        pending[ticket] = Request(owner: owner, kind: kind, valid: valid)
        if beginSequence {
            let initialDelay = kind == .thinking ? thinkingDelay : firstDelay
            startBreathingLoop(initialDelay: initialDelay)
        }
        return ticket
    }

    func finish(_ ticket: Ticket?) {
        guard let ticket, pending.removeValue(forKey: ticket) != nil, pending.isEmpty else { return }
        stopAll()
    }

    func cancel(owner: UUID?) {
        if let owner {
            acknowledgedKeys.remove(AckKey(owner: owner, kind: .thinking))
            acknowledgedKeys.remove(AckKey(owner: owner, kind: .operation))
        }
        let previousCount = pending.count
        pending = pending.filter { $0.value.owner != owner }
        if previousCount > 0, pending.isEmpty { stopAll() }
    }

    /// Once music starts, stop the shared wait sound even if other tools are still returning.
    func handOffToPlayback(_ ticket: Ticket?) {
        guard let ticket, pending[ticket] != nil else { return }
        stopAll()
    }

    func stopAll() {
        pending.removeAll()
        task?.cancel()
        task = nil
        stop()
    }

    private func startBreathingLoop(initialDelay: Duration) {
        task?.cancel()
        task = Task { [weak self, initialDelay, repeatInterval, maxBreaths] in
            do {
                try await Task.sleep(for: initialDelay)
                try Task.checkCancellation()
                guard let self else { return }
                guard self.playIfPending(scale: 1.0) else {
                    self.task = nil
                    return
                }
                guard let repeatInterval, maxBreaths > 1 else {
                    self.task = nil
                    return
                }
                let taper = [1.0, 0.78, 0.62, 0.50]
                for breath in 1..<maxBreaths {
                    try await Task.sleep(for: repeatInterval)
                    try Task.checkCancellation()
                    let scale = breath < taper.count ? taper[breath] : 0.48
                    guard self.playIfPending(scale: scale) else { break }
                }
                self.task = nil
            } catch {
                // Task cancelled when work finished or user dismissed.
            }
        }
    }

    @discardableResult
    private func playIfPending(scale: Double) -> Bool {
        pending = pending.filter { $0.value.valid() }
        let setting = volume()
        guard !pending.isEmpty, setting > 0 else {
            stopAll()
            return false
        }
        // Prefer operation timbre whenever any desktop/system tool is active alongside thinking.
        let activeKind: Kind = pending.values.contains(where: { $0.kind == .operation }) ? .operation : .thinking
        for request in pending.values {
            if let owner = request.owner {
                acknowledgedKeys.insert(AckKey(owner: owner, kind: activeKind))
            }
        }
        playCue(activeKind, setting, scale)
        return true
    }
}
