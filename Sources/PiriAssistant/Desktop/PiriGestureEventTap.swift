import CoreGraphics
import Foundation
import os.lock

/// A session event tap has its own run loop so a busy UI never stalls WindowServer.
final class PiriGestureEventTap: @unchecked Sendable {
    private struct Session {
        let id: UUID
        let port: CFMachPort?
        let runLoop: CFRunLoop?
    }

    private final class Context {
        let tap: PiriGestureEventTap
        let sessionID: UUID

        init(tap: PiriGestureEventTap, sessionID: UUID) {
            self.tap = tap
            self.sessionID = sessionID
        }
    }

    private let state = OSAllocatedUnfairLock<Session?>(initialState: nil)
    private let eventTypes: [CGEventType]
    private let listenOnly: Bool
    private let handle: (CGEventType, CGEvent, (CGEvent) -> Void) -> Bool

    init(eventTypes: [CGEventType], listenOnly: Bool,
         handle: @escaping (CGEventType, CGEvent, (CGEvent) -> Void) -> Bool) {
        self.eventTypes = eventTypes
        self.listenOnly = listenOnly
        self.handle = handle
    }

    func start(onResult: @escaping (Bool) -> Void) {
        let id = UUID()
        guard state.withLock({ session in
            guard session == nil else { return false }
            session = Session(id: id, port: nil, runLoop: nil)
            return true
        }) else { return }

        let thread = Thread { [weak self] in
            self?.run(id: id, onResult: onResult)
        }
        thread.name = listenOnly ? "Piri.selection-events" : "Piri.lasso-events"
        thread.qualityOfService = listenOnly ? .userInitiated : .userInteractive
        thread.start()
    }

    func stop() {
        let previous = state.withLock { session in
            let previous = session
            session = nil
            return previous
        }
        guard let runLoop = previous?.runLoop, let port = previous?.port else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
            CFMachPortInvalidate(port)
            CFRunLoopStop(runLoop)
        }
        CFRunLoopWakeUp(runLoop)
    }

    private func run(id: UUID, onResult: @escaping (Bool) -> Void) {
        let mask = eventTypes.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let context = Context(tap: self, sessionID: id)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: listenOnly ? .headInsertEventTap : .tailAppendEventTap,
            options: listenOnly ? .listenOnly : .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, userInfo in
                guard let userInfo else { return .passUnretained(event) }
                let context = Unmanaged<Context>.fromOpaque(userInfo).takeUnretainedValue()
                let pass = context.tap.receive(type, event: event, sessionID: context.sessionID) {
                    $0.tapPostEvent(proxy)
                }
                return pass ? .passUnretained(event) : nil
            },
            userInfo: Unmanaged.passUnretained(context).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0), let runLoop = CFRunLoopGetCurrent() else {
            let reportFailure = state.withLock { session in
                guard session?.id == id else { return false }
                session = nil
                return true
            }
            if reportFailure { DispatchQueue.main.async { onResult(false) } }
            return
        }

        CFRunLoopAddSource(runLoop, source, .commonModes)
        nonisolated(unsafe) let installedPort = port
        nonisolated(unsafe) let installedRunLoop = runLoop
        let stillRequested = state.withLock { session in
            guard session?.id == id else { return false }
            session = Session(id: id, port: installedPort, runLoop: installedRunLoop)
            return true
        }
        defer {
            withExtendedLifetime(context) { CFMachPortInvalidate(port) }
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            state.withLock { session in
                if session?.id == id { session = nil }
            }
        }
        guard stillRequested else { return }
        CGEvent.tapEnable(tap: port, enable: true)
        DispatchQueue.main.async { [weak self] in
            if self?.state.withLock({ $0?.id == id }) == true { onResult(true) }
        }
        CFRunLoopRun()
    }

    private func receive(_ type: CGEventType, event: CGEvent, sessionID: UUID,
                         restore: (CGEvent) -> Void) -> Bool {
        state.withLock { session in
            guard session?.id == sessionID, let port = session?.port else { return true }
            switch type {
            case .tapDisabledByTimeout, .tapDisabledByUserInput:
                CGEvent.tapEnable(tap: port, enable: true)
                _ = handle(type, event, restore)
                return true
            default:
                return handle(type, event, restore)
            }
        }
    }
}

/// Buffers just the first right press. A regular click is replayed for macOS and the front app.
final class PiriRightLassoEvents: @unchecked Sendable {
    enum Action {
        case began(CGPoint, UUID)
        case moved(CGPoint, UUID)
        case ended(CGPoint, UUID)
        case interrupted(UUID)
    }

    private struct Track {
        let down: CGEvent
        let origin: CGPoint
        let ownerEpoch: UUID
        var isLasso = false
    }

    private struct Configuration {
        var enabled = false
        var excludedFrames: [CGRect] = []
        var ownerEpoch: UUID?
    }

    private let config = OSAllocatedUnfairLock(initialState: Configuration())
    private let callback: (Action) -> Void

    // Only the right event tap's run loop accesses this state.
    private var track: Track?

    init(callback: @escaping (Action) -> Void) {
        self.callback = callback
    }

    func configure(enabled: Bool, excludedFrames: [CGRect], ownerEpoch: UUID? = nil) {
        config.withLock {
            $0.enabled = enabled
            $0.excludedFrames = excludedFrames
            $0.ownerEpoch = ownerEpoch ?? $0.ownerEpoch ?? UUID()
        }
    }

    private func publish(_ action: Action) {
        DispatchQueue.main.async { [callback] in callback(action) }
    }

    func handle(_ type: CGEventType, event: CGEvent, restore: (CGEvent) -> Void) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let track, track.isLasso { publish(.interrupted(track.ownerEpoch)) }
            track = nil
            return true
        default:
            break
        }

        if OrbPointerTransport.isSyntheticDesktopEvent(event) { return true }
        let point = event.location
        switch type {
        case .rightMouseDown:
            track = nil
            let config = config.withLock { $0 }
            guard config.enabled,
                  event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty,
                  event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()),
                  event.getIntegerValueField(.eventTargetUnixProcessID) != Int64(getpid()),
                  !config.excludedFrames.contains(where: { $0.contains(point) }),
                  let ownerEpoch = config.ownerEpoch, let down = event.copy() else { return true }
            track = Track(down: down, origin: point, ownerEpoch: ownerEpoch)
            return false
        case .rightMouseDragged:
            guard var track else { return true }
            let pressEpoch = track.ownerEpoch
            if !track.isLasso,
               hypot(point.x - track.origin.x, point.y - track.origin.y) >= 8,
               config.withLock({ $0.enabled && $0.ownerEpoch == pressEpoch }) {
                track.isLasso = true
                self.track = track
                publish(.began(track.origin, track.ownerEpoch))
            }
            if track.isLasso { publish(.moved(point, track.ownerEpoch)) }
            return false
        case .rightMouseUp:
            guard let track else { return true }
            self.track = nil
            if track.isLasso {
                publish(.ended(point, track.ownerEpoch))
                return false
            }
            // Restore the saved press at this tap, immediately before propagating the real
            // release. Neither event goes through this tap a second time.
            let original = track.down.getIntegerValueField(.eventTargetUnixProcessID)
            let current = event.getIntegerValueField(.eventTargetUnixProcessID)
            guard original == 0 || current == 0 || original == current else { return false }
            restore(track.down)
            return true
        default:
            return true
        }
    }
}
