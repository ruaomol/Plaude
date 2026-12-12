import AVFAudio
import CoreAudio
import OSLog

/// All hardware graph changes share one queue. VPIO reconfiguration, attaching
/// nodes and stopping the device can wait on Core Audio and must not hold AppKit.
final class ClawdAudioGraph:@unchecked Sendable {
    private let queue=DispatchQueue(label:"local.plaude.clawd-audio-device",qos:.userInitiated)
    private let lock=NSLock()
    private var inputToken:UUID?
    private var outputEpoch=0,voiceEpoch=0
    private var running=false
    // Access below this line only on queue, including the first engine creation.
    private var engine:AVAudioEngine?
    private var players:[AVAudioPlayerNode]=[]
    private var characterPlayer:AVAudioPlayerNode?
    private var voiceBus:AVAudioMixerNode?
    private var playbackEcho: CallPlaybackEcho?
    private var tappedPlayback = false
    private var musicPlayer:AVAudioPlayerNode?
    private var musicFormat:AVAudioFormat?
    private var musicQueued=0
    private var musicDucked=false
    private var musicRamping=false
    private let musicFeed=CallMusicFeed()
    private var voiceLanes=Array(repeating:false,count:16)
    private var tappedToken:UUID?
    private var voiceRoute=false
    private var capture:Capture?
    private var routeSignature=""
    private var routeBlock:AudioObjectPropertyListenerBlock?
    private var engineConfigurationObserver:NSObjectProtocol?
    private var routeRefresh:DispatchWorkItem?
    private var routeRetries=0
    private var routeRetrySignature=""
    private var routeRecoveredAt:ContinuousClock.Instant?
    private struct Capture {
        let token:UUID
        let format:AVAudioFormat
        let receive:(AVAudioPCMBuffer,Float)->Void
    }
    private let makeEngine:()->AVAudioEngine
    init(makeEngine:@escaping()->AVAudioEngine = { AVAudioEngine() }) {
        self.makeEngine=makeEngine
        musicFeed.onData={ [weak self] in self?.queue.async { self?.pumpMusic() } }
    }
    deinit {
        unwatchRoute()
        // The last owner can be a closing SwiftUI window. Retain the actual
        // device/nodes until this queue releases them, rather than in AppKit ARC.
        let retiredEngine=engine,retiredPlayers=players,retiredCharacter=characterPlayer,retiredMusic=musicPlayer
        musicFeed.stop()
        queue.async { retiredPlayers.forEach { $0.stop() };retiredCharacter?.stop();retiredMusic?.stop();retiredEngine?.stop() }
    }
    var isRunning:Bool { lock.lock();defer { lock.unlock() };return running }
    private func markRunning(_ value:Bool) {
        lock.lock();running=value;lock.unlock()
        if !value { musicQueued=0 }
    }
    private func inputIsCurrent(_ token:UUID)->Bool { lock.lock();defer { lock.unlock() };return inputToken == token }
    func reserveInput(_ token:UUID) { lock.lock();inputToken=token;lock.unlock() }
    private func device()->AVAudioEngine {
        if let engine { return engine }
        let value=makeEngine();engine=value;return value
    }
    private func outputNodes(_ engine:AVAudioEngine) {
        guard players.isEmpty else { return }
        // Speech has its own bus so the call-volume control cannot mute music,
        // and music is not one of the lanes stop(voiceOnly:) clears.
        let speech=AVAudioMixerNode();engine.attach(speech)
        let format=AVAudioFormat(standardFormatWithSampleRate:22050,channels:1)!
        engine.connect(speech,to:engine.mainMixerNode,format:format);voiceBus=speech
        for _ in 0..<16 {
            let player=AVAudioPlayerNode();engine.attach(player)
            engine.connect(player,to:speech,format:format);players.append(player)
        }
        let character=AVAudioPlayerNode();engine.attach(character)
        engine.connect(character,to:speech,format:format);characterPlayer=character
        let musicFormat=AVAudioFormat(standardFormatWithSampleRate:CallMusicRoute.sampleRate,channels:2)!
        let music=AVAudioPlayerNode();engine.attach(music)
        engine.connect(music,to:engine.mainMixerNode,format:musicFormat)
        engine.mainMixerNode.outputVolume=1
        musicPlayer=music;self.musicFormat=musicFormat
    }
    private func setSpeechVolume(_ engine:AVAudioEngine,_ volume:Float) {
        (voiceBus ?? engine.mainMixerNode).outputVolume=volume
    }
    private func alignVoiceRoute(_ engine:AVAudioEngine) throws {
        let input=engine.inputNode.outputFormat(forBus:0)
        let mixer=engine.mainMixerNode,output=engine.outputNode
        // Only VPIO requires matching capture/render CLIENT formats. A normal
        // Bluetooth headset output keeps its own hardware rate and channels.
        let target=engine.inputNode.isVoiceProcessingEnabled ? input:output.outputFormat(forBus:0)
        guard input.sampleRate>0,input.channelCount>0,target.sampleRate>0,target.channelCount>0 else { throw NSError(domain:"ClawdCallSpeech",code:3) }
        if mixer.outputFormat(forBus:0).isEqual(target),output.inputFormat(forBus:0).isEqual(target) { voiceRoute=true;return }
        if engine.isRunning { engine.stop();markRunning(false) }
        engine.connect(mixer,to:output,format:target)
        voiceRoute=true
    }
    private func applyPolicy(_ engine:AVAudioEngine) throws {
        let route=CallAudioRoute.current
        let signature="\(route.input.id):\(route.output.id):\(route.allowsVoiceProcessing)"
        let changed=signature != routeSignature
        let input=engine.inputNode
        if engine.isRunning, input.isVoiceProcessingEnabled != route.allowsVoiceProcessing {
            engine.stop();markRunning(false)
        }
        try CallAudioPolicy.configure(input,route:route)
        try alignVoiceRoute(engine)
        routeSignature=signature
        if changed,!route.allowsVoiceProcessing,route.usesSplitDevices {
            Logger(subsystem:"local.plaude",category:"CallAudio").info("Split input/output route; capturing the selected microphone instead of the output device")
        }
    }
    @available(macOS 26.0, *)
    private func installCapture(_ capture:Capture) throws {
        let engine=device(),node=engine.inputNode
        removeCaptureTaps(from:node)
        try applyPolicy(engine)
        let input=node.outputFormat(forBus:0)
        guard input.sampleRate>0,input.channelCount>0 else { throw NSError(domain:"ClawdCallSpeech",code:3) }
        node.isVoiceProcessingInputMuted=false
        let token=capture.token,receive=capture.receive
        let converter=CallInputConverter(to:capture.format)
        // An independent USB microphone and speaker cannot use the same VPIO
        // route. Reference the actual rendered stream while keeping both
        // selected devices and the live microphone tap.
        let echo = node.isVoiceProcessingEnabled ? nil : CallPlaybackEcho()
        playbackEcho=echo
        do {
            if let echo, let voiceBus {
                try voiceBus.installPlaudeTap(onBus:0,bufferSize:1024,format:nil) { buffer,time in echo.record(buffer, at:time) }
                tappedPlayback=true
            }
            // AVAudioEngine owns the input bus format. A snapshot taken before
            // its hardware negotiation can differ from the incoming PCM.
            try node.installPlaudeTap(onBus:0,bufferSize:1024,format:nil) { [weak self] buffer,time in
                guard self?.inputIsCurrent(token) == true else { return }
                let nearEnd=echo?.filter(buffer, at:time) ?? buffer
                let level=SpeechListen.level(of:nearEnd)
                for part in converter.convert(nearEnd) { receive(part,level) }
            }
        } catch {
            removeCaptureTaps(from:node)
            throw error
        }
        tappedToken=token
        self.capture=capture
    }
    private func routeAddress(_ selector:AudioObjectPropertySelector)->AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:selector,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    }
    @available(macOS 26.0, *)
    private func watchRoute(_ engine:AVAudioEngine) {
        lock.lock();let existing=routeBlock;lock.unlock()
        guard existing == nil else { return }
        let block:AudioObjectPropertyListenerBlock={ [weak self] _,_ in self?.scheduleRouteRefresh() }
        lock.lock();routeBlock=block;lock.unlock()
        var input=routeAddress(kAudioHardwarePropertyDefaultInputDevice),output=routeAddress(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&input,queue,block)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&output,queue,block)
        // Core Audio can renegotiate formats without replacing either default
        // device. AVAudioEngine may stop itself in that case.
        engineConfigurationObserver=NotificationCenter.default.addObserver(
            forName:.AVAudioEngineConfigurationChange,object:engine,queue:nil
        ) { [weak self,weak engine] _ in
            self?.queue.async { [weak self,weak engine] in
                guard let self,let engine,self.engine === engine else { return }
                self.scheduleRouteRefresh()
            }
        }
    }
    private func unwatchRoute() {
        lock.lock();let block=routeBlock;routeBlock=nil;lock.unlock()
        routeRefresh?.cancel();routeRefresh=nil
        if let engineConfigurationObserver {
            NotificationCenter.default.removeObserver(engineConfigurationObserver)
            self.engineConfigurationObserver=nil
        }
        guard let block else { return }
        var input=routeAddress(kAudioHardwarePropertyDefaultInputDevice),output=routeAddress(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&input,queue,block)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),&output,queue,block)
    }
    @available(macOS 26.0, *)
    private func scheduleRouteRefresh() {
        guard let token=capture?.token,inputIsCurrent(token) else { return }
        routeRefresh?.cancel()
        let work=DispatchWorkItem { [weak self] in
            guard let self,inputIsCurrent(token) else { return }
            refreshInputRoute()
        }
        routeRefresh=work
        queue.asyncAfter(deadline:.now()+0.25,execute:work)
    }
    @available(macOS 26.0, *)
    private func refreshInputRoute() {
        guard let capture,inputIsCurrent(capture.token) else { return }
        let route=CallAudioRoute.current
        let requested="\(route.input.id):\(route.output.id):\(route.allowsVoiceProcessing)"
        let engine=device()
        guard requested != routeSignature || !engine.isRunning else { return }
        if requested != routeRetrySignature || routeRecoveredAt.map({ $0.duration(to:.now) >= .seconds(2) }) == true {
            routeRetrySignature=requested;routeRetries=0
        }
        guard routeRetries < 3 else { return }
        routeRetries += 1
        routeRecoveredAt=nil
        if engine.isRunning { engine.stop();markRunning(false) }
        do {
            try installCapture(capture)
            guard inputIsCurrent(capture.token) else { removeInput(capture.token);return }
            if !engine.isRunning { engine.prepare();try engine.start() }
            markRunning(true);routeRecoveredAt = .now;pumpMusic()
        } catch {
            Logger(subsystem:"local.plaude",category:"CallAudio").error("Microphone route refresh failed: \(error.localizedDescription,privacy:.public)")
            if engine.isRunning { engine.stop() }
            removeCaptureTaps(from:engine.inputNode)
            markRunning(false)
            routeSignature=""
            guard routeRetries < 3 else { return }
            queue.asyncAfter(deadline:.now()+0.4) { [self] in
                if inputIsCurrent(capture.token) { refreshInputRoute() }
            }
        }
    }
    struct FormatSnapshot:Sendable {
        let inputRate:Double
        let renderRate:Double
        let hardwareRenderRate:Double
        let inputChannels:UInt32
        let renderChannels:UInt32
        let voiceProcessing:Bool
        let running:Bool
    }
    func inputSnapshot() async->FormatSnapshot? {
        await withCheckedContinuation { result in
            queue.async { [self] in
                guard voiceRoute,let engine else { result.resume(returning:nil);return }
                let input=engine.inputNode.outputFormat(forBus:0),output=engine.outputNode.inputFormat(forBus:0)
                result.resume(returning:.init(inputRate:input.sampleRate,renderRate:output.sampleRate,hardwareRenderRate:engine.outputNode.outputFormat(forBus:0).sampleRate,inputChannels:input.channelCount,renderChannels:output.channelCount,voiceProcessing:engine.inputNode.isVoiceProcessingEnabled,running:engine.isRunning))
            }
        }
    }
    func prepareInput(_ token:UUID) async throws {
        try await withCheckedThrowingContinuation { (result:CheckedContinuation<Void,Error>) in
            queue.async { [self] in
                do {
                    guard inputIsCurrent(token) else { throw CancellationError() }
                    let engine=device()
                    // Wire output once, before capture starts. Connecting each
                    // player nodes to a live VPIO graph caused connection stalls.
                    outputNodes(engine)
                    try applyPolicy(engine)
                    guard inputIsCurrent(token) else { throw CancellationError() }
                    result.resume()
                } catch { result.resume(throwing:error) }
            }
        }
    }
    @available(macOS 26.0, *)
    func startInput(_ token:UUID,format:AVAudioFormat,receive:@escaping(AVAudioPCMBuffer,Float)->Void) async throws {
        try await withCheckedThrowingContinuation { (result:CheckedContinuation<Void,Error>) in
            queue.async { [self] in
                do {
                    guard inputIsCurrent(token) else { throw CancellationError() }
                    let installed=Capture(token:token,format:format,receive:receive)
                    try installCapture(installed)
                    // A hangup can arrive while a driver is preparing. Invalidate
                    // synchronously, then discard these buffers without publishing ready.
                    guard inputIsCurrent(token) else { removeInput(token);throw CancellationError() }
                    let engine=device()
                    if !engine.isRunning { engine.prepare();try engine.start() };markRunning(true);pumpMusic()
                    routeRetries=0;routeRetrySignature=routeSignature;routeRecoveredAt=nil
                    watchRoute(engine)
                    result.resume()
                } catch {
                    let failure=error as NSError
                    Logger(subsystem:"local.plaude",category:"CallAudio").error("Input startup failed: \(failure.domain,privacy:.public) code=\(failure.code,privacy:.public)")
                    removeInput(token);result.resume(throwing:error)
                }
            }
        }
    }
    private func removeCaptureTaps(from node:AVAudioInputNode) {
        if tappedToken != nil { node.removeTap(onBus:0);tappedToken=nil }
        if tappedPlayback { voiceBus?.removeTap(onBus:0);tappedPlayback=false }
        playbackEcho?.reset();playbackEcho=nil
    }
    private func removeInput(_ token:UUID) {
        if capture?.token == token { capture=nil }
        guard tappedToken == token,let engine else { return }
        removeCaptureTaps(from:engine.inputNode)
        // Removing the tap and invalidating its token already blocks delivery.
        // A hardware VPIO mute can survive engine.stop() and silence a later
        // independent dictation engine; do not leave the device input muted.
        engine.inputNode.isVoiceProcessingInputMuted=false
    }
    func cancelInput(_ token:UUID,stopDevice:Bool) {
        lock.lock();if inputToken == token { inputToken=nil };lock.unlock()
        queue.async { [self] in
            removeInput(token)
            if stopDevice { stopIfIdle() }
        }
    }
    func setVolume(_ volume:Float) { queue.async { [self] in if let engine { setSpeechVolume(engine,volume) } } }
    private enum Playback {
        case timed(index:Int, at:Double)
        case character
    }
    func play(_ samples:[Float],index:Int,at time:Double,voice:Bool,volume:Float,completion:(()->Void)?=nil,failure:((Error)->Void)?=nil) {
        enqueue(samples,playback:.timed(index:index,at:time),voice:voice,volume:volume,completion:completion,failure:failure)
    }
    func playCharacterPCM(_ samples:[Float],volume:Float) {
        enqueue(samples,playback:.character,voice:true,volume:volume,completion:nil,failure:nil)
    }
    private func enqueue(_ samples:[Float],playback:Playback,voice:Bool,volume:Float,completion:(()->Void)?,failure:((Error)->Void)?) {
        lock.lock();let output=outputEpoch,speech=voiceEpoch;lock.unlock()
        queue.async { [self] in
            lock.lock();let current=output == outputEpoch && (!voice || speech == voiceEpoch);lock.unlock()
            guard current else { completion?();return }
            do {
                let engine=device();outputNodes(engine)
                setSpeechVolume(engine,volume)
                if !engine.isRunning { engine.prepare();try engine.start();markRunning(true);pumpMusic() }
                lock.lock();let stillCurrent=output == outputEpoch && (!voice || speech == voiceEpoch);lock.unlock()
                guard stillCurrent else { completion?();return }
                guard let format=AVAudioFormat(standardFormatWithSampleRate:22050,channels:1),
                      let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count)) else { completion?();return }
                buffer.frameLength=buffer.frameCapacity
                samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from:$0.baseAddress!,count:$0.count) }
                let player:AVAudioPlayerNode
                let when:AVAudioTime?
                switch playback {
                case let .timed(index,time):
                    let now=ProcessInfo.processInfo.systemUptime
                    when=AVAudioTime(hostTime:mach_absolute_time()+AVAudioTime.hostTime(forSeconds:max(0,time-now)))
                    player=players[index];voiceLanes[index]=voice
                case .character:
                    guard let characterPlayer else { return }
                    player=characterPlayer
                    // A nil time appends after the last buffer on this sample
                    // clock, or plays as soon as possible if the queue is empty.
                    when=nil
                }
                player.scheduleBuffer(buffer,at:when,options:[],completionCallbackType:.dataPlayedBack) { _ in completion?() }
                if !player.isPlaying { player.play() }
            } catch { markRunning(false);failure?(error);completion?() }
        }
    }
    func stop(voiceOnly:Bool=false,pauseDevice:Bool=false) {
        lock.lock();voiceEpoch += 1;if !voiceOnly { outputEpoch += 1 };lock.unlock()
        queue.async { [self] in
            characterPlayer?.stop()
            for i in players.indices where !voiceOnly || voiceLanes[i] { players[i].stop();voiceLanes[i]=false }
            if pauseDevice,let engine { engine.pause();markRunning(false);musicQueued=0 }
        }
    }
    private func stopIfIdle() {
        lock.lock();let idle=inputToken == nil;lock.unlock()
        guard idle else { return }
        unwatchRoute();capture=nil;routeSignature="";routeRetries=0;routeRetrySignature="";routeRecoveredAt=nil
        // Stop and release the complete device graph after the final call cue.
        // Retaining a stopped voice-processing unit also retains its device
        // negotiation/mute state across call -> dictation -> call transitions.
        if let engine {
            engine.stop()
            removeCaptureTaps(from:engine.inputNode)
            if engine.inputNode.isVoiceProcessingEnabled {
                engine.inputNode.isVoiceProcessingInputMuted=false
                do { try engine.inputNode.setVoiceProcessingEnabled(false) }
                catch { Logger(subsystem:"local.plaude",category:"CallAudio").error("VPIO release failed; retiring graph: \(error.localizedDescription,privacy:.public)") }
            }
        }
        players.forEach { $0.stop() };players=[];voiceLanes=Array(repeating:false,count:16)
        characterPlayer?.stop();characterPlayer=nil
        musicPlayer?.stop();musicPlayer=nil;musicFormat=nil;voiceBus=nil;musicQueued=0
        engine=nil;tappedToken=nil;voiceRoute=false;markRunning(false)
    }
    func finishCall() { queue.async { [self] in stopIfIdle() } }
    /// Attaches speech and music nodes without starting the device. Tests use this
    /// to prove the mix graph exists before any microphone or speaker IO.
    func prepareMixNodesForTests() async {
        await withCheckedContinuation { result in
            queue.async { [self] in
                outputNodes(device())
                result.resume()
            }
        }
    }
    /// Publish the mix fifo before any call playback. mpv then writes PCM here
    /// instead of opening the voice-processing device.
    func beginCallMusic() { musicFeed.start() }
    func endCallMusic() {
        musicFeed.stop()
        queue.async { [self] in musicPlayer?.stop();musicQueued=0 }
    }
    func setMusicDucked(_ value:Bool) {
        queue.async { [self] in
            guard musicDucked != value else { return }
            musicDucked=value
            rampMusicGain()
        }
    }
    private func rampMusicGain() {
        guard let musicPlayer else { return }
        let target:Float=musicDucked ? CallMusicRoute.duckGain:1
        let next=musicPlayer.volume+(target-musicPlayer.volume)*0.4
        musicPlayer.volume=abs(next-target)<0.03 ? target:next
        guard musicPlayer.volume != target else { musicRamping=false;return }
        guard !musicRamping else { return }
        musicRamping=true
        queue.asyncAfter(deadline:.now()+0.03) { [self] in musicRamping=false;rampMusicGain() }
    }
    private func pumpMusic() {
        guard let engine,engine.isRunning,let musicPlayer,let musicFormat else { return }
        while musicQueued < 4 {
            guard let buffer=AVAudioPCMBuffer(pcmFormat:musicFormat,frameCapacity:960) else { return }
            guard musicFeed.available >= 480 else { return }
            let frames=musicFeed.take(into:buffer)
            guard frames > 0 else { return }
            musicQueued += 1
            musicPlayer.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack) { [weak self] _ in
                self?.queue.async { [weak self] in
                    guard let self else { return }
                    self.musicQueued=max(0,self.musicQueued-1)
                    self.pumpMusic()
                }
            }
        }
        if !musicPlayer.isPlaying { musicPlayer.play() }
        rampMusicGain()
    }
    func drain() async { await withCheckedContinuation { result in queue.async { result.resume() } } }
}

/// One converter per active mic tap. The first negotiated buffer and later
/// format changes define the source used by SpeechAnalyzer.
@available(macOS 26.0, *)
final class CallInputConverter {
    private let target:AVAudioFormat
    private var converter:AVAudioConverter?

    init(to target:AVAudioFormat) { self.target=target }

    func convert(_ buffer:AVAudioPCMBuffer)->[AVAudioPCMBuffer] {
        guard buffer.frameLength>0 else { return [] }
        if converter?.inputFormat.isEqual(buffer.format) != true {
            converter=AVAudioConverter(from:buffer.format,to:target)
        }
        guard let converter else { return [] }
        return SpeechListen.convert(buffer,using:converter,to:target)
    }
}
