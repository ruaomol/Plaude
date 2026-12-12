import AVFAudio
import Darwin
import Foundation

/// Call music is decoded by the existing mpv process, but it must not open the
/// output device itself. Voice-processing IO owns that device and both ducks and
/// renegotiates it, which stutters a second Core Audio client and fights speech.
/// The call graph renders this PCM on its own mixer, so speech and music share
/// one clock and one echo-cancellation reference.
enum CallMusicRoute {
    static let sampleRate = 48_000.0
    static let duckGain: Float = 0.32
    /// Python `call_music.mix_paths()` uses this same default. A test may point
    /// the daemon at another directory; the app always listens here.
    static var fifo: String { "/tmp/plaude-call-mix-\(getuid()).pcm" }
    static var flag: String { "/tmp/plaude-call-mix-\(getuid()).mix" }
}

/// Interleaved stereo float. One reader thread produces, the audio queue consumes.
final class CallMusicRing: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float]
    private var read = 0
    private var write = 0
    private let capacity: Int
    init(frames: Int) {
        capacity = max(8, frames)
        samples = [Float](repeating: 0, count: capacity * 2)
    }
    var availableFrames: Int { lock.lock(); defer { lock.unlock() }; return stored }
    var freeFrames: Int { lock.lock(); defer { lock.unlock() }; return capacity - 1 - stored }
    private var stored: Int { (write - read + capacity) % capacity }
    func reset() { lock.lock(); read = 0; write = 0; lock.unlock() }
    func writeInterleaved(_ input: UnsafePointer<Float>, frames: Int) -> Int {
        lock.lock(); defer { lock.unlock() }
        let count = min(frames, capacity - 1 - stored)
        guard count > 0 else { return 0 }
        for frame in 0..<count {
            let slot = (write + frame) % capacity
            samples[slot * 2] = input[frame * 2]
            samples[slot * 2 + 1] = input[frame * 2 + 1]
        }
        write = (write + count) % capacity
        return count
    }
    /// Copies planar non-interleaved frames into an existing PCM buffer. Returns 0 when empty.
    func take(into buffer: AVAudioPCMBuffer) -> Int {
        lock.lock(); defer { lock.unlock() }
        let frames = min(Int(buffer.frameCapacity), stored)
        guard frames > 0, let channels = buffer.floatChannelData else { return 0 }
        for frame in 0..<frames {
            let slot = (read + frame) % capacity
            channels[0][frame] = samples[slot * 2]
            if buffer.format.channelCount > 1 { channels[1][frame] = samples[slot * 2 + 1] }
        }
        read = (read + frames) % capacity
        buffer.frameLength = AVAudioFrameCount(frames)
        return frames
    }
}

/// Opens the mix fifo only while this process is the call listening for it.
/// The flag carries our pid so a crashed app cannot redirect a later player.
final class CallMusicFeed: @unchecked Sendable {
    var onData: (@Sendable () -> Void)?
    private let ring = CallMusicRing(frames: 48_000 / 4)
    private let state = NSLock()
    private var fd: Int32 = -1
    private var reading = false
    private var notify = false
    func start() {
        state.lock()
        if reading { state.unlock(); return }
        reading = true
        state.unlock()
        let fifo = CallMusicRoute.fifo
        if access(fifo, F_OK) != 0 {
            if mkfifo(fifo, 0o600) != 0, errno != EEXIST {
                state.lock(); reading = false; state.unlock()
                return
            }
        }
        let opened = open(fifo, O_RDWR | O_NONBLOCK)
        guard opened >= 0 else { state.lock(); reading = false; state.unlock(); return }
        state.lock(); fd = opened; state.unlock()
        try? "\(getpid())\n".write(toFile: CallMusicRoute.flag, atomically: true, encoding: .utf8)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.readLoop() }
    }
    func stop() {
        state.lock()
        reading = false
        let opened = fd
        fd = -1
        state.unlock()
        if opened >= 0 { close(opened) }
        if let text = try? String(contentsOfFile: CallMusicRoute.flag, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines) == "\(getpid())" {
            unlink(CallMusicRoute.flag)
        }
        ring.reset()
    }
    var available: Int { ring.availableFrames }
    func take(into buffer: AVAudioPCMBuffer) -> Int { ring.take(into: buffer) }
    private func readLoop() {
        var raw = [Float](repeating: 0, count: 2048 * 2)
        while true {
            state.lock()
            let opened = fd
            let active = reading
            state.unlock()
            guard active, opened >= 0 else { return }
            if ring.freeFrames < 2048 {
                usleep(5_000)
                continue
            }
            var pollfd = pollfd(fd: opened, events: Int16(POLLIN), revents: 0)
            if poll(&pollfd, 1, 40) <= 0 { continue }
            let bytes = raw.withUnsafeMutableBytes { Darwin.read(opened, $0.baseAddress, $0.count) }
            guard bytes >= MemoryLayout<Float>.size * 2 else { continue }
            let frames = bytes / (MemoryLayout<Float>.size * 2)
            let wrote = raw.withUnsafeBufferPointer { pointer -> Int in
                guard let base = pointer.baseAddress else { return 0 }
                return ring.writeInterleaved(base, frames: frames)
            }
            guard wrote > 0 else { continue }
            state.lock()
            let scheduled = notify
            if !scheduled { notify = true }
            state.unlock()
            if !scheduled {
                onData?()
                state.lock(); notify = false; state.unlock()
            }
        }
    }
}
