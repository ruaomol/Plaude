import PiKit
import AppKit
import AVFAudio
import JavaScriptCore
import NaturalLanguage

enum ClawdPerformanceAssets {
    static var directory: URL {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("Companion"), FileManager.default.fileExists(atPath: url.appendingPathComponent("phonemes.js").path) { return url }
        return PlaudeEdition.resourceRoot.appendingPathComponent("Resources/Companion")
    }
}

struct ClawdSpeechUnit: Sendable {
    var at: Int
    var key: String
    var tone: Int
    var stress: Bool
    var weak: Bool
    var position: Int
    var count: Int
    var ending: String
    var language: String = "zh"
}

/// Coopanion's unchanged multilingual pronunciation algorithm runs in the
/// system JavaScriptCore, with a read-only, allowlisted local dictionary shim.
/// No Node process, Web Audio, remote service or additional TTS model is used.
final class ClawdPhonemizer: @unchecked Sendable {
    static let shared=ClawdPhonemizer()
    private let queue = DispatchQueue(label: "local.plaude.clawd-phonemes", qos: .userInitiated)
    private var context: JSContext?
    func warmUp() { units("你好 Hello こんにちは",language:"zh") { _ in } }
    static func language(for text:String,fallback:String)->String {
        switch NLLanguageRecognizer.dominantLanguage(for:text) {
        case .japanese: return "ja"
        case .english: return "en"
        case .simplifiedChinese,.traditionalChinese: return "zh"
        default: return fallback
        }
    }
    func units(_ text: String, language: String, completion: @escaping @MainActor ([ClawdSpeechUnit]) -> Void) {
        queue.async { [self] in
            if context == nil, let c = JSContext() {
                let root = ClawdPerformanceAssets.directory
                let read: @convention(block) (String) -> String = { path in
                    let name = URL(fileURLWithPath: path).lastPathComponent
                    let allowed = ["bank.json", "zh.json", "en.tsv.gz", "ja-ipadic.tsv.gz", "ja-unihan.tsv.gz"]
                    guard allowed.contains(name) else { return "" }
                    let url = name == "bank.json" ? root.appendingPathComponent(name) : root.appendingPathComponent("data").appendingPathComponent(name.replacingOccurrences(of: ".gz", with: ""))
                    return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                }
                c.setObject(read, forKeyedSubscript: "clawdReadSpeechData" as NSString)
                if let js = try? String(contentsOf: root.appendingPathComponent("phonemes.js"), encoding: .utf8) { c.evaluateScript(js) }
                context = c
            }
            context?.exception = nil
            let values = context?.objectForKeyedSubscript("ClawdPhonemes")?.objectForKeyedSubscript("units")?.call(withArguments: [text, language]).toArray() as? [[String: Any]] ?? []
            let raw = Array(text.utf16)
            let units = values.compactMap { value -> ClawdSpeechUnit? in
                guard let at = value["at"] as? Int, let key = value["key"] as? String else { return nil }
                return .init(at: at, key: key, tone: value["tone"] as? Int ?? 0, stress: value["stress"] as? Bool ?? false,
                             weak: value["weak"] as? Bool ?? false, position: value["pos"] as? Int ?? 0, count: value["of"] as? Int ?? 1, ending: value["end"] as? String ?? "", language: ClawdVoiceTempo.language(at: at, utf16: raw, fallback: language))
            }
            Task { @MainActor in completion(units) }
        }
    }
}

enum ClawdSoundCue:String,CaseIterable {
    case step,skid,jump,land,grab,squeak,whoosh,chirps,shake,hmm,yawn,snore,purr,poke,shiver,look,dance,nod,spin,happy,wink,love,surprised,angry,sad,shy,tick,pop,sparkle,select,babble,blub,listenStart,listenEnd
    case pet,attention,callConnected,callEnded
    case petTouch,petHop,petBounce,petStroke,petDockSnap,petNudge
    var upstreamName:String {
        switch self {
        case .pet:return "purr"
        case .attention:return "surprised"
        case .callConnected:return "listenStart"
        case .callEnded:return "listenEnd"
        default:return rawValue
        }
    }
    var isNativeFoley:Bool {
        [.petTouch,.petHop,.petBounce,.petStroke,.petDockSnap,.petNudge].contains(self)
    }
    var movement:Bool { [.step,.skid,.jump,.land,.whoosh,.chirps,.shake,.nod,.spin,.shiver,.dance,.look,.petHop,.petBounce,.petDockSnap,.petNudge].contains(self) }
}

/// Match the level of streamed character speech to the native voice bank.
/// Measure only active audio and carry the analysis window across PCM packets.
struct ClawdCharacterLevel {
    private var speechPower: Float = 0.005
    private var windowPower: Float = 0
    private var windowFrames = 0
    // Character references have different mastering levels. Start at unity so
    // the first PCM packet does not hard-limit hotter Yui material before the
    // rolling RMS estimate has enough samples to settle.
    private var gain: Float = 1.0
    private var targetGain: Float = 1.0

    mutating func render(_ samples: [Float]) -> [Float] {
        samples.map { sample in
            gain += (targetGain - gain) / (22_050 * 0.060)
            let amplified = sample * gain

            windowPower += sample * sample
            windowFrames += 1
            if windowFrames == 441 {
                let power = windowPower / Float(windowFrames)
                if power >= 0.000324 { // Exclude 20 ms windows below -35 dBFS.
                    speechPower += (power - speechPower) * 0.14
                    targetGain = min(2, max(1, 0.096 / speechPower.squareRoot()))
                }
                windowPower = 0
                windowFrames = 0
            }

            // Preserve ordinary speech dynamics. Rare peaks ease toward
            // 0.86 full-scale, leaving headroom at the shared mixer.
            let excess = abs(amplified) - 0.78
            guard excess > 0 else { return amplified }
            let limited = 0.78 + excess / (1 + excess / 0.22)
            return amplified.sign == .minus ? -limited : limited
        }
    }
}


/// Original bank and the upstream's tone/envelope families, rendered through
/// native PCM buffers. The bounded player pool can cancel scheduled audio in
/// the same turn that its bubble disappears.
@MainActor final class ClawdAudio {
    private let preferences: InterfacePreferences
    private let graph:ClawdAudioGraph
    private let sharedGraph:Bool
    private var busyUntil = Array(repeating: 0.0, count: 16)
    private var voiceLane = Array(repeating: false, count: 16)
    private var voiceWindows:[Range<Double>]=[]
    private var voiceEnabled=true
    private(set) var scheduledCues:[ClawdSoundCue:Int]=[:]
    private(set) var queuedEffects=0
    private var clips: [String: [Double]] = [:]
    private var bank: [Float] = []
    private var bankRate = 22050.0
    private var bankPitch = 364.0
    private var characterLevel = ClawdCharacterLevel()
    private var generation = 0
    private var shown = false
    private(set) var finishing=false
    private var lastCue: [ClawdSoundCue: Double] = [:]
    private(set) var cueRequests:[ClawdSoundCue:Int]=[:]
    private(set) var scheduledUnits = 0
    private(set) var cancellations = 0
    private let dryRun: Bool
    var onVoiceUnit: (() -> Void)?
    var onVoiceEnvelope: ((Float) -> Void)?
    var engineRunning: Bool { graph.isRunning }
    func hasAudibleVoice(at time:Double)->Bool {
        guard shown,voiceEnabled,preferences.clawdSounds,preferences.clawdSoundVolume>0,dryRun || engineRunning else { return false }
        voiceWindows.removeAll { $0.upperBound<=time }
        return voiceWindows.contains { $0.contains(time) }
    }
    private let sampleRate = 22050.0
    init(preferences: InterfacePreferences, dryRun: Bool? = nil, graph:ClawdAudioGraph? = nil) {
        self.preferences = preferences
        self.graph=graph ?? ClawdAudioGraph();sharedGraph=graph != nil
        self.dryRun = dryRun ?? (ProcessInfo.processInfo.environment["PLAUDE_CLAWD_SILENT_TESTS"] == "1")
    }
    var isAvailable: Bool { !bank.isEmpty && !clips.isEmpty }
    func setShown(_ value: Bool) {
        // A redial owns the graph immediately. The previous call's completion
        // must never pause it after the new microphone has started.
        if value && finishing { stop() }
        if shown && !value { stop() }; shown = value
        if !preferences.clawdSounds { stop() }
        if !dryRun { graph.setVolume(Float(preferences.clawdSoundVolume)) }
    }
    private func loadBank() {
        guard bank.isEmpty else { return }
        let root = ClawdPerformanceAssets.directory
        guard let data = try? Data(contentsOf: root.appendingPathComponent("bank.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let units = json["units"] as? [String: [Double]],
              let file = try? AVAudioFile(forReading: root.appendingPathComponent("voice.caf")),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil, let channel = buffer.floatChannelData?[0] else { return }
        bank = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        bankRate = file.processingFormat.sampleRate; clips = units; bankPitch = json["hz"] as? Double ?? 364
    }
    func length(of unit: ClawdSpeechUnit) -> Double {
        loadBank(); return (clips[unit.key]?[1] ?? 0.09) / (preferences.clawdVoicePitch / bankPitch)
    }
    @discardableResult func voice(_ unit: ClawdSpeechUnit, at time: Double)->Bool {
        guard shown, voiceEnabled, preferences.clawdSounds, preferences.clawdVoice else { return false }
        let samples=voiceSamples(for:unit)
        guard !samples.isEmpty else { return false }
        guard play(samples, at:time,voice:true) else { return false }
        scheduledUnits += 1
        announceVoice(at: time)
        return true
    }
    /// Project character speech on the call clock while its single player
    /// queues the actual packets contiguously on the device's sample clock.
    @discardableResult func playCharacterPCM(_ samples: [Float], at time: Double) -> Bool {
        guard shown, voiceEnabled, preferences.clawdSounds, preferences.clawdSoundVolume > 0,
              !samples.isEmpty else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let start = max(now, time)
        let rendered = characterLevel.render(samples)
        projectVoice(rendered, from: start, now: now)
        if !dryRun { graph.playCharacterPCM(rendered, volume: Float(preferences.clawdSoundVolume)) }
        if let onset = rendered.firstIndex(where: { abs($0) > 0.004 }) {
            announceVoice(at: start + Double(onset) / sampleRate)
        }
        return true
    }
    private func announceVoice(at time: Double) {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now()+max(0,time-ProcessInfo.processInfo.systemUptime)) { [weak self] in
            guard let self, self.generation == token, self.shown else { return }; self.onVoiceUnit?()
        }
    }
    /// The same bank rendering is used by live output and offline voice checks.
    func voiceSamples(for unit:ClawdSpeechUnit)->[Float] {
        loadBank()
        guard let clip = clips[unit.key], clip.count == 2, !bank.isEmpty else { return [] }
        let start = Int(clip[0] * bankRate), count = Int(clip[1] * bankRate)
        guard start >= 0, count > 1, start + count <= bank.count else { return [] }
        let baseRate = preferences.clawdVoicePitch / bankPitch
        let question = unit.ending.contains("?") || unit.ending.contains("？")
        let exclaim = unit.ending.contains("!") || unit.ending.contains("！")
        var semitones = (unit.position == 0 ? 0.8 : 0) - 0.06 * Double(unit.position) + (unit.stress ? 1 : 0) + (exclaim ? 1 : 0)
        let last = unit.position == unit.count - 1
        if question && unit.position == unit.count - 2 { semitones += 1.5 }
        if question && last { semitones += 2 }
        let tone: [Double] = [1: [0.8,0.8], 2: [-0.6,1.6], 3: [-1,-1.8,-0.6], 4: [1.6,-1.2], 5: [-0.8,-0.8]][unit.tone] ?? [0,0]
        var samples: [Float] = [], position = 0.0
        while position < Double(count - 1), samples.count < 22050 {
            let progress = position / Double(count), x = progress * Double(tone.count - 1), a = Int(x), b = min(tone.count - 1, a + 1)
            let bend = (tone[a] + (tone[b] - tone[a]) * (x - Double(a))) * 0.35 + (question && last ? progress * 3 : 0)
            let i = Int(position), f = Float(position - Double(i))
            samples.append((bank[start+i] * (1-f) + bank[start+i+1] * f) * (exclaim ? 0.56 : 0.45))
            position += bankRate / sampleRate * baseRate * pow(2, (semitones + bend) / 12)
        }
        return samples
    }
    func setVoiceEnabled(_ value:Bool) {
        if voiceEnabled && !value { stopVoice() };voiceEnabled=value
    }
    func cue(_ cue:ClawdSoundCue,value:Int=0) {
        guard shown,preferences.clawdSounds,(!cue.movement || preferences.clawdMovementSounds), (cue != .babble || voiceEnabled) else { return }
        let now=ProcessInfo.processInfo.systemUptime
        let gap:Double=cue == .callConnected || cue == .callEnded ? 0:cue == .blub || cue == .pop || cue == .select || cue == .petTouch || cue == .petNudge ? 0.045:cue == .petBounce ? 0.07:cue == .petStroke ? 0.24:cue == .step ? 0.19:cue == .babble || cue == .tick ? 0.06:cue == .pet || cue == .purr ? 2.5:0.12
        guard now-(lastCue[cue] ?? -.infinity)>=gap else { return }
        lastCue[cue]=now;cueRequests[cue,default:0] += 1
        if play(ClawdSoundEffects.samples(cue,value:value),at:now,voice:false,cue:cue) { scheduledCues[cue,default:0] += 1 }
    }
    /// Close interaction/speech input immediately, then keep output alive only
    /// until the final buffer has actually played through the device.
    func finish(with cue:ClawdSoundCue?,completion:@escaping @MainActor ()->Void) {
        stop()
        let audible=shown && preferences.clawdSounds && preferences.clawdSoundVolume>0
        shown=false
        guard audible,let cue else { completion();return }
        let token=generation
        finishing=true;cueRequests[cue,default:0] += 1
        if play(ClawdSoundEffects.samples(cue),at:ProcessInfo.processInfo.systemUptime,voice:false,cue:cue,completion:{ [self] in
            guard finishing,generation == token else { return }
            stop();completion()
        }) { scheduledCues[cue,default:0] += 1 }
        else { stop();completion() }
    }
    @discardableResult private func play(_ samples:[Float],at time:Double,voice:Bool,cue:ClawdSoundCue?=nil,completion:(@MainActor ()->Void)?=nil)->Bool {
        guard !samples.isEmpty else { return false }
        let now=ProcessInfo.processInfo.systemUptime
        var start=max(now,time)
        // Voice, UI/touch and ambience have independent capacity. A snore or
        // long purr cannot swallow confirmation, microphone or landing cues.
        let ambient:Bool = cue.map { [.snore,.yawn,.look,.hmm,.dance,.blub].contains($0) } ?? false
        let movement=cue?.movement == true
        let range=voice ? 0..<6:ambient ? 14..<16:movement ? 10..<14:6..<10
        guard let index=range.min(by:{busyUntil[$0]<busyUntil[$1]}) else { return false }
        if busyUntil[index]>start+0.002 {
            if voice { return false }
            // Bounded scheduling preserves a rapid burst instead of silently
            // dropping a cue. Per-cue throttles prevent an unbounded queue.
            guard busyUntil[index]-start<0.18 else { return false }
            start=busyUntil[index];queuedEffects += 1
        }
        voiceLane[index]=voice || cue == .babble
        busyUntil[index] = start + Double(samples.count)/sampleRate
        if voiceLane[index] { projectVoice(samples, from: start, now: now) }
        if dryRun {
            if let completion { DispatchQueue.main.asyncAfter(deadline:.now()+max(0,busyUntil[index]-now)) { completion() } }
            return true
        }
        graph.play(samples,index:index,at:start,voice:voiceLane[index],volume:Float(preferences.clawdSoundVolume)) {
            if let completion { Task { @MainActor in completion() } }
        }
        return true
    }
    private func projectVoice(_ samples: [Float], from start: Double, now: Double) {
        let end = start + Double(samples.count) / sampleRate
        voiceWindows.removeAll { $0.upperBound <= now }
        voiceWindows.append(start..<end)
        guard onVoiceEnvelope != nil else { return }
        let token = generation, stride = 735
        let delay = max(0, start - now)
        for offset in Swift.stride(from: 0, to: samples.count, by: stride) {
            let chunk = samples[offset..<min(samples.count, offset + stride)]
            let rms = sqrt(chunk.reduce(Float(0)) { $0 + $1 * $1 } / Float(chunk.count)) * Float(preferences.clawdSoundVolume)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + Double(offset) / sampleRate) { [weak self] in
                guard let self, self.generation == token, self.shown else { return }
                self.onVoiceEnvelope?(rms)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + Double(samples.count) / sampleRate) { [weak self] in
            guard let self, self.generation == token else { return }
            self.onVoiceEnvelope?(0)
        }
    }
    func setMusicDucked(_ value:Bool) { graph.setMusicDucked(value) }
    func stopVoice() {
        onVoiceEnvelope?(0);generation += 1;cancellations += 1
        characterLevel = ClawdCharacterLevel()
        if !dryRun { graph.stop(voiceOnly:true) }
        for i in voiceLane.indices where voiceLane[i] {
            busyUntil[i]=0;voiceLane[i]=false
        }
        voiceWindows=[]
    }
    func stop() {
        generation += 1; cancellations += 1;finishing=false
        characterLevel = ClawdCharacterLevel()
        if !dryRun { graph.stop(pauseDevice:!sharedGraph) };busyUntil = Array(repeating: 0, count: 16)
        voiceWindows=[];voiceLane=Array(repeating:false,count:16)
    }
}
