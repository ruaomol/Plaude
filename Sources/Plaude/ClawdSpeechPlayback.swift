import AppKit
import PiKit
import NaturalLanguage

/// Native adapter of Coopanion speech.js's begin/reveal/stop contract. The
/// unchanged phonemizer supplies the original bank's units. Audio and ink have
/// independent clocks; asynchronous pronunciation never delays the next glyph.
@MainActor final class ClawdSpeechPlayback {
    private let phonemizer=ClawdPhonemizer.shared
    private let audio:ClawdAudio
    private let preferences:InterfacePreferences
    private var clock=ClawdVoiceClock()
    private var lagScale=1.0
    private var text=""
    private var raw:[UInt16]=[]
    private var units:[Int:[ClawdSpeechUnit]]=[:]
    private var readyThrough=0
    private var revealedThrough=0
    private var processedThrough=0
    private var complete=true
    private var flushedThrough=0
    private var generation=0
    private var requesting=false
    // Caption ticks can revisit an unchanged, unfinished word for many frames.
    // Reuse its lexical boundary, including an empty prefix, until actual text
    // or completion/flush state changes. Pronunciation stays on the same queue.
    private var stableRequest:(fallback:String,language:String,text:String)?
    private(set) var isAcknowledging = false
    var onBabble:(()->Void)?
    var onSpeak:((Int)->Void)?
    var end:Double { clock.end }
    private var now:Double { ProcessInfo.processInfo.systemUptime }
    init(audio:ClawdAudio,preferences:InterfacePreferences) { self.audio=audio;self.preferences=preferences }
    func warmUp() { phonemizer.warmUp() }
    @discardableResult func acknowledge(_ phrase: String, language: String) -> Bool {
        guard preferences.clawdSounds, preferences.clawdVoice,
              preferences.clawdSoundVolume > 0, text.isEmpty, !requesting,
              let prepared = ClawdToolAcknowledgement.prepared(phrase, language: language) else { return false }
        // No pronunciation request or prefetch enters the live serial slot.
        // The current voice settings render the precomputed original units.
        stop(); text = phrase; raw = Array(phrase.utf16)
        isAcknowledging = true
        units = Dictionary(grouping: prepared, by: \.at); readyThrough = raw.count
        lagScale = prepared.map { 1 / ClawdVoiceTempo.multiplier(for: $0.language) }.max() ?? 1
        revealedThrough = raw.count; flushRevealed()
        return end > now
    }
    func stopAcknowledgement() {
        if isAcknowledging { stop() }
    }
    func begin(_ text:String) {
        stop();self.text=text;raw=Array(text.utf16)
        if preferences.clawdSounds && preferences.clawdVoice { prepare() }
    }
    func append(_ text:String) {
        // Ready model prose wins immediately, including while the courtesy
        // buffer is still playing. There is no hold or second playback queue.
        stopAcknowledgement()
        guard self.text != text else { return }
        self.text=text;raw=Array(text.utf16);complete=false;stableRequest=nil
        if preferences.clawdSounds && preferences.clawdVoice { prepare() }
    }
    func finish() {
        guard !complete else { return };complete=true;stableRequest=nil
        if preferences.clawdSounds && preferences.clawdVoice { prepare() }
    }
    /// Eidolon's FlushVoice drains the completed segment even if the next
    /// segment is still being generated. Keep its boundary across new deltas
    /// arriving while the pronunciation job is in flight.
    func flush() {
        flushedThrough=raw.count;stableRequest=nil
        if preferences.clawdSounds && preferences.clawdVoice { prepare() }
    }
    /// The upstream dictionary resolves whole words and Japanese readings. A
    /// partial word must stay pending: its syllable can start at an offset the
    /// typewriter has already passed. Pronounce completed runs immediately,
    /// and flush the trailing run at a segment/turn boundary. Chinese words
    /// can stream without punctuation: the unchanged bank reads Han characters
    /// independently. Keep the last word pending so a Japanese prefix such as
    /// 今日 can acquire its kana before choosing a pronunciation.
    private func stableText(language:String)->String {
        Self.stableText(text, language: language, complete: complete, flushedThrough: flushedThrough)
    }
    /// Shared lexical streaming boundary for Small C and Bot audio. Preserve
    /// the unfinished English/Japanese word; Chinese streams by native tokens.
    nonisolated static func stableText(_ text: String, language: String, complete: Bool, flushedThrough: Int = 0) -> String {
        guard !complete else { return text }
        var end=text.endIndex
        while end>text.startIndex {
            let previous=text.index(before:end)
            let character=text[previous]
            if !character.isLetter && !character.isNumber && character != "'" && character != "’" && character != "ー" { break }
            end=previous
        }
        if language == "zh",end<text.endIndex {
            let words=NLTokenizer(unit:.word)
            words.string=text;words.setLanguage(.simplifiedChinese)
            var last:Range<String.Index>?
            words.enumerateTokens(in:end..<text.endIndex) { range,_ in last=range;return true }
            if let last { end=max(end,last.lowerBound) }
        }
        if text[..<end].utf16.count<flushedThrough {
            end=String.Index(utf16Offset:flushedThrough,in:text)
        }
        return String(text[..<end])
    }
    private func prepare() {
        guard !requesting,readyThrough<raw.count else { return }
        let fallback=InterfaceLanguage.current.hasPrefix("ja") ? "ja":InterfaceLanguage.current.hasPrefix("en") ? "en":"zh"
        let language:String
        let requested:String
        if let cached=stableRequest,cached.fallback == fallback {
            language=cached.language
            requested=cached.text
        } else {
            language=ClawdPhonemizer.language(for:text,fallback:fallback)
            requested=stableText(language:language)
            stableRequest=(fallback,language,requested)
        }
        guard !requested.isEmpty,requested.utf16.count>readyThrough else { return }
        requesting=true
        let token=generation
        phonemizer.units(requested,language:language) { [weak self] result in
            guard let self,self.generation == token else { return }
            self.requesting=false;self.units=Dictionary(grouping:result,by:\.at);self.readyThrough=requested.utf16.count
            // Slower runs can leave queued audio before a Chinese run. Keep
            // their allowance through this reply instead of dropping Chinese
            // syllables when the source script switches back.
            self.lagScale=max(self.lagScale,result.map { 1/ClawdVoiceTempo.multiplier(for:$0.language) }.max() ?? 1)
            self.flushRevealed()
            // At most one pronunciation job in flight. Fast token arrivals
            // replace its pending tail rather than queuing obsolete requests.
            self.prepare()
        }
    }
    func reveal(_ offsets:Range<Int>) {
        guard !offsets.isEmpty else { return }
        revealedThrough=max(revealedThrough,offsets.upperBound)
        if preferences.clawdSounds && preferences.clawdVoice {
            flushRevealed();prepare()
        } else { for i in offsets where i<raw.count {
            if let scalar=UnicodeScalar(raw[i]),CharacterSet.letters.contains(scalar) {
                audio.cue(.babble,value:Int(raw[i]));onBabble?()
                onSpeak?(i)
            }
        } }
    }
    private func flushRevealed() {
        let through=min(revealedThrough,readyThrough)
        guard through>processedThrough else { return }
        for offset in processedThrough..<through { speak(offset) }
        processedThrough=through
    }
    private func speak(_ offset:Int) {
        guard raw.indices.contains(offset) else { return }
        if let scalar=UnicodeScalar(raw[offset]) { clock.mark(Character(String(scalar))) }
        let n=now+0.02
        if clock.end<n-2 { clock.reset(n) }
        var announced=false
        for unit in units[offset] ?? [] {
            if let time=clock.place(now:n,weak:unit.weak,final:unit.position>=unit.count-2,rate:ClawdVoiceTempo.rate(preferences.clawdVoiceRate,language:unit.language),length:audio.length(of:unit),lagScale:lagScale),audio.voice(unit,at:time),!announced {
                announced=true;let token=generation
                DispatchQueue.main.asyncAfter(deadline:.now()+max(0,time-now)) { [weak self] in
                    guard let self,self.generation == token else { return }
                    self.onSpeak?(offset+1)
                }
            }
        }
        if !announced {
            let token=generation
            DispatchQueue.main.asyncAfter(deadline:.now()+max(0,clock.end-now)) { [weak self] in
                guard let self,self.generation == token else { return };self.onSpeak?(offset+1)
            }
        }
    }
    func stop() {
        isAcknowledging = false
        generation += 1;requesting=false;stableRequest=nil;units=[:];readyThrough=0;text="";raw=[];complete=true;flushedThrough=0
        revealedThrough=0;processedThrough=0;lagScale=1
        audio.stopVoice();clock.reset(now)
    }
}
