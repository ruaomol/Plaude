import AVFAudio
import CoreAudio
import OSLog

/// All hardware graph changes share one queue. VPIO reconfiguration, attaching
/// nodes and stopping the device can wait on Core Audio and must not hold AppKit.
final class CallAudioGraph: @unchecked Sendable {
    static let playbackSampleRate = 48_000.0

    private let queue = DispatchQueue(label: "local.oregairu.call-audio-device", qos: .userInitiated)
    private let lock = NSLock()
    private var inputToken: UUID?
    private var voiceEpoch = 0
    // Access below this line only on queue, including the first engine creation.
    private var engine: AVAudioEngine?
    private var characterPlayer: AVAudioPlayerNode?
    private var playbackPaused = false
    private var preparedVoiceInput = false
    private var voiceBus: AVAudioMixerNode?
    private var playbackEcho: CallPlaybackEcho?
    private var tappedPlayback = false
    private var tappedToken: UUID?
    private var capture: Capture?
    private var routeSignature = ""
    private var routeBlock: AudioObjectPropertyListenerBlock?
    private var engineConfigurationObserver: NSObjectProtocol?
    private var routeRefresh: DispatchWorkItem?
    private var routeRetries = 0
    private var routeRetrySignature = ""
    private var routeRecoveredAt: ContinuousClock.Instant?
    private struct Capture {
        let token: UUID
        let format: AVAudioFormat
        let receive: (AVAudioPCMBuffer, Float) -> Void
    }
    private let makeEngine: () -> AVAudioEngine
    init(makeEngine: @escaping () -> AVAudioEngine = { AVAudioEngine() }) {
        self.makeEngine = makeEngine
    }
    deinit {
        unwatchRoute()
        // The last owner can be a closing SwiftUI window. Retain the actual
        // device/nodes until this queue releases them, rather than in AppKit ARC.
        let retiredEngine = engine
        let retiredCharacter = characterPlayer
        queue.async {
            retiredCharacter?.stop()
            retiredEngine?.stop()
        }
    }
    private func inputIsCurrent(_ token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return inputToken == token
    }
    func reserveInput(_ token: UUID) {
        lock.lock()
        inputToken = token
        lock.unlock()
    }
    private func device() -> AVAudioEngine {
        if let engine { return engine }
        let value = makeEngine()
        engine = value
        return value
    }
    private func outputNodes(_ engine: AVAudioEngine) {
        guard characterPlayer == nil else { return }
        let speech = AVAudioMixerNode()
        let player = AVAudioPlayerNode()
        let format = AVAudioFormat(standardFormatWithSampleRate: Self.playbackSampleRate, channels: 1)!
        engine.attach(speech)
        engine.attach(player)
        engine.connect(player, to: speech, format: format)
        engine.connect(speech, to: engine.mainMixerNode, format: format)
        voiceBus = speech
        characterPlayer = player
    }
    private func alignVoiceRoute(_ engine: AVAudioEngine) throws {
        let input = engine.inputNode.outputFormat(forBus: 0)
        let mixer = engine.mainMixerNode
        let output = engine.outputNode
        // Only VPIO requires matching capture/render CLIENT formats. A normal
        // Bluetooth headset output keeps its own hardware rate and channels.
        let target = engine.inputNode.isVoiceProcessingEnabled ? input : output.outputFormat(forBus: 0)
        guard input.sampleRate > 0, input.channelCount > 0, target.sampleRate > 0, target.channelCount > 0 else {
            throw NSError(domain: "CallSpeech", code: 3)
        }
        if mixer.outputFormat(forBus: 0).isEqual(target), output.inputFormat(forBus: 0).isEqual(target) { return }
        if engine.isRunning { engine.stop() }
        engine.connect(mixer, to: output, format: target)
    }
    private func applyPolicy(_ engine: AVAudioEngine) throws {
        preparedVoiceInput = true
        let route = CallAudioRoute.current
        let signature = "\(route.input.id):\(route.output.id):\(route.allowsVoiceProcessing)"
        let changed = signature != routeSignature
        let input = engine.inputNode
        if engine.isRunning, input.isVoiceProcessingEnabled != route.allowsVoiceProcessing {
            engine.stop()
        }
        try CallAudioPolicy.configure(input, route: route)
        try alignVoiceRoute(engine)
        routeSignature = signature
        if changed, !route.allowsVoiceProcessing, route.usesSplitDevices {
            Logger(subsystem: "local.oregairu", category: "CallAudio").info(
                "Split input/output route; capturing the selected microphone instead of the output device")
        }
    }
    private func installCapture(_ capture: Capture) throws {
        let engine = device()
        let node = engine.inputNode
        removeCaptureTaps(from: node)
        try applyPolicy(engine)
        let input = node.outputFormat(forBus: 0)
        guard input.sampleRate > 0, input.channelCount > 0 else { throw NSError(domain: "CallSpeech", code: 3) }
        node.isVoiceProcessingInputMuted = false
        let token = capture.token
        let receive = capture.receive
        let converter = CallInputConverter(to: capture.format)
        // An independent USB microphone and speaker cannot use the same VPIO
        // route. Reference the actual rendered stream while keeping both
        // selected devices and the live microphone tap.
        let echo = node.isVoiceProcessingEnabled ? nil : CallPlaybackEcho()
        playbackEcho = echo
        do {
            if let echo, let voiceBus {
                try voiceBus.installCallAudioTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, time in
                    echo.record(buffer, at: time)
                }
                tappedPlayback = true
            }
            // AVAudioEngine owns the input bus format. A snapshot taken before
            // its hardware negotiation can differ from the incoming PCM.
            try node.installCallAudioTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, time in
                guard self?.inputIsCurrent(token) == true else { return }
                let nearEnd = echo?.filter(buffer, at: time) ?? buffer
                let level = CallPCM.level(of: nearEnd)
                for part in converter.convert(nearEnd) { receive(part, level) }
            }
        } catch {
            removeCaptureTaps(from: node)
            throw error
        }
        tappedToken = token
        self.capture = capture
    }
    private func routeAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    private func watchRoute(_ engine: AVAudioEngine) {
        lock.lock()
        let existing = routeBlock
        lock.unlock()
        guard existing == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleRouteRefresh() }
        lock.lock()
        routeBlock = block
        lock.unlock()
        var input = routeAddress(kAudioHardwarePropertyDefaultInputDevice)
        var output = routeAddress(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &input, queue, block)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, queue, block)
        // Core Audio can renegotiate formats without replacing either default
        // device. AVAudioEngine may stop itself in that case.
        engineConfigurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self, weak engine] _ in
            self?.queue.async { [weak self, weak engine] in
                guard let self, let engine, self.engine === engine else { return }
                self.scheduleRouteRefresh()
            }
        }
    }
    private func unwatchRoute() {
        lock.lock()
        let block = routeBlock
        routeBlock = nil
        lock.unlock()
        routeRefresh?.cancel()
        routeRefresh = nil
        if let engineConfigurationObserver {
            NotificationCenter.default.removeObserver(engineConfigurationObserver)
            self.engineConfigurationObserver = nil
        }
        guard let block else { return }
        var input = routeAddress(kAudioHardwarePropertyDefaultInputDevice)
        var output = routeAddress(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &input, queue, block)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, queue, block)
    }
    private func scheduleRouteRefresh() {
        guard let token = capture?.token, inputIsCurrent(token) else { return }
        routeRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, inputIsCurrent(token) else { return }
            refreshInputRoute()
        }
        routeRefresh = work
        queue.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
    private func refreshInputRoute() {
        guard let capture, inputIsCurrent(capture.token) else { return }
        let route = CallAudioRoute.current
        let requested = "\(route.input.id):\(route.output.id):\(route.allowsVoiceProcessing)"
        let engine = device()
        guard requested != routeSignature || !engine.isRunning else { return }
        if requested != routeRetrySignature || routeRecoveredAt.map({ $0.duration(to: .now) >= .seconds(2) }) == true {
            routeRetrySignature = requested
            routeRetries = 0
        }
        guard routeRetries < 3 else { return }
        routeRetries += 1
        routeRecoveredAt = nil
        if engine.isRunning { engine.stop() }
        do {
            try installCapture(capture)
            guard inputIsCurrent(capture.token) else {
                removeInput(capture.token)
                return
            }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
            routeRecoveredAt = .now
        } catch {
            Logger(subsystem: "local.oregairu", category: "CallAudio").error(
                "Microphone route refresh failed: \(error.localizedDescription,privacy:.public)")
            if engine.isRunning { engine.stop() }
            removeCaptureTaps(from: engine.inputNode)
            routeSignature = ""
            guard routeRetries < 3 else { return }
            queue.asyncAfter(deadline: .now() + 0.4) { [self] in
                if inputIsCurrent(capture.token) { refreshInputRoute() }
            }
        }
    }
    func prepareInput(_ token: UUID) async throws {
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    guard inputIsCurrent(token) else { throw CancellationError() }
                    let engine = device()
                    // Wire output once, before capture starts. Connecting each
                    // player nodes to a live VPIO graph caused connection stalls.
                    outputNodes(engine)
                    try applyPolicy(engine)
                    guard inputIsCurrent(token) else { throw CancellationError() }
                    result.resume()
                } catch { result.resume(throwing: error) }
            }
        }
    }
    func startInput(_ token: UUID, format: AVAudioFormat, receive: @escaping (AVAudioPCMBuffer, Float) -> Void)
        async throws
    {
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    guard inputIsCurrent(token) else { throw CancellationError() }
                    let installed = Capture(token: token, format: format, receive: receive)
                    try installCapture(installed)
                    // A hangup can arrive while a driver is preparing. Invalidate
                    // synchronously, then discard these buffers without publishing ready.
                    guard inputIsCurrent(token) else {
                        removeInput(token)
                        throw CancellationError()
                    }
                    let engine = device()
                    if !engine.isRunning {
                        engine.prepare()
                        try engine.start()
                    }
                    routeRetries = 0
                    routeRetrySignature = routeSignature
                    routeRecoveredAt = nil
                    watchRoute(engine)
                    result.resume()
                } catch {
                    let failure = error as NSError
                    Logger(subsystem: "local.oregairu", category: "CallAudio").error(
                        "Input startup failed: \(failure.domain,privacy:.public) code=\(failure.code,privacy:.public)")
                    removeInput(token)
                    result.resume(throwing: error)
                }
            }
        }
    }
    private func removeCaptureTaps(from node: AVAudioInputNode) {
        if tappedToken != nil {
            node.removeTap(onBus: 0)
            tappedToken = nil
        }
        if tappedPlayback {
            voiceBus?.removeTap(onBus: 0)
            tappedPlayback = false
        }
        playbackEcho?.reset()
        playbackEcho = nil
    }
    private func removeInput(_ token: UUID) {
        if capture?.token == token { capture = nil }
        guard tappedToken == token, let engine else { return }
        removeCaptureTaps(from: engine.inputNode)
        // Removing the tap and invalidating its token already blocks delivery.
        // A hardware VPIO mute can survive engine.stop() and silence a later
        // independent dictation engine; do not leave the device input muted.
        engine.inputNode.isVoiceProcessingInputMuted = false
    }
    func cancelInput(_ token: UUID, stopDevice: Bool) {
        lock.lock()
        if inputToken == token { inputToken = nil }
        lock.unlock()
        queue.async { [self] in
            removeInput(token)
            if stopDevice { stopIfIdle() }
        }
    }
    func playCharacterPCM(
        _ samples: [Float], completion: @escaping () -> Void,
        failure: @escaping (Error) -> Void, scheduled: (() -> Void)? = nil
    ) {
        lock.lock()
        let epoch = voiceEpoch
        lock.unlock()
        queue.async { [self] in
            guard currentVoice(epoch), !samples.isEmpty else {
                completion()
                return
            }
            do {
                let engine = device()
                outputNodes(engine)
                if !engine.isRunning {
                    engine.prepare()
                    try engine.start()
                }
                guard currentVoice(epoch),
                    let characterPlayer,
                    let format = AVAudioFormat(standardFormatWithSampleRate: Self.playbackSampleRate, channels: 1),
                    let sampleCount = AVAudioFrameCount(exactly: samples.count),
                    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: sampleCount),
                    let destination = buffer.floatChannelData?[0]
                else {
                    completion()
                    return
                }
                buffer.frameLength = sampleCount
                samples.withUnsafeBufferPointer { copy in
                    if let base = copy.baseAddress { destination.update(from: base, count: copy.count) }
                }
                // Appending at nil time avoids gaps between streamed packets.
                characterPlayer.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in completion() }
                if !playbackPaused, !characterPlayer.isPlaying { characterPlayer.play() }
                scheduled?()
            } catch {
                failure(error)
                completion()
            }
        }
    }

    private func currentVoice(_ epoch: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return epoch == voiceEpoch
    }

    func stopPlayback() {
        lock.lock()
        voiceEpoch += 1
        lock.unlock()
        queue.async { [self] in
            playbackPaused = false
            characterPlayer?.stop()
        }
    }

    func pausePlayback() {
        queue.async { [self] in
            playbackPaused = true
            characterPlayer?.pause()
        }
    }

    func resumePlayback() {
        queue.async { [self] in
            playbackPaused = false
            if engine?.isRunning == true { characterPlayer?.play() }
        }
    }
    private func stopIfIdle() {
        lock.lock()
        let idle = inputToken == nil
        lock.unlock()
        guard idle else { return }
        unwatchRoute()
        capture = nil
        routeSignature = ""
        routeRetries = 0
        routeRetrySignature = ""
        routeRecoveredAt = nil
        // Stop and release the complete device graph after the final call cue.
        // Retaining a stopped voice-processing unit also retains its device
        // negotiation/mute state across call -> dictation -> call transitions.
        if let engine {
            engine.stop()
            if preparedVoiceInput {
                let input = engine.inputNode
                removeCaptureTaps(from: input)
                if input.isVoiceProcessingEnabled {
                    input.isVoiceProcessingInputMuted = false
                    do { try input.setVoiceProcessingEnabled(false) } catch {
                        Logger(subsystem: "local.oregairu", category: "CallAudio").error(
                            "VPIO release failed; retiring graph: \(error.localizedDescription,privacy:.public)")
                    }
                }
            }
        }
        characterPlayer?.stop()
        characterPlayer = nil
        playbackPaused = false
        preparedVoiceInput = false
        voiceBus = nil
        engine = nil
        tappedToken = nil
    }
    func finishCall() { queue.async { [self] in stopIfIdle() } }

}

/// One converter per active mic tap. The first negotiated buffer and later
/// format changes define the source used by SpeechAnalyzer.
final class CallInputConverter {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to target: AVAudioFormat) { self.target = target }

    func convert(_ buffer: AVAudioPCMBuffer) -> [AVAudioPCMBuffer] {
        guard buffer.frameLength > 0 else { return [] }
        if converter?.inputFormat.isEqual(buffer.format) != true {
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        guard let converter else { return [] }
        return CallPCM.convert(buffer, using: converter, to: target)
    }
}

enum CallPCM {
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        let channels = Int(buffer.format.channelCount)
        var largest: Float = 0
        for channel in 0..<channels {
            var sum: Float = 0
            for index in 0..<frames {
                let lane = buffer.format.isInterleaved ? 0 : channel
                let offset = buffer.format.isInterleaved ? index * channels + channel : index
                let sample: Float
                if let data = buffer.floatChannelData {
                    sample = data[lane][offset]
                } else if let data = buffer.int16ChannelData {
                    sample = Float(data[lane][offset]) / 32768
                } else {
                    continue
                }
                sum += sample * sample
            }
            largest = max(largest, (sum / Float(frames)).squareRoot())
        }
        return largest
    }

    static func convert(
        _ buffer: AVAudioPCMBuffer,
        using converter: AVAudioConverter,
        to format: AVAudioFormat
    ) -> [AVAudioPCMBuffer] {
        let ratio = format.sampleRate / max(1, buffer.format.sampleRate)
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard capacity > 0,
            let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
        else { return [] }

        var delivered = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if delivered {
                inputStatus.pointee = .noDataNow
                return nil
            }
            delivered = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return [] }
        return [output]
    }
}
