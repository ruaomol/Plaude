import AppKit
import JavaScriptCore

/// The original Coopanion tone/noise recipes run unchanged in JavaScriptCore;
/// only Web Audio's oscillators/envelopes/filters are rendered as native PCM.
@MainActor enum ClawdSoundEffects {
    private static let context:JSContext? = {
        let c=JSContext()
        guard let source=try? String(contentsOf:ClawdPerformanceAssets.directory.appendingPathComponent("sfx.js"),encoding:.utf8) else { return nil }
        c?.evaluateScript(source);return c
    }()
    private static var cache:[String:[Float]]=[:]
    static func samples(_ cue:ClawdSoundCue,value:Int=0)->[Float] {
        if cue.isNativeFoley {
            let level = min(2, max(0, value))
            let key = cue.rawValue + ":" + String(level)
            if let cached = cache[key] { return cached }
            let rendered = nativeFoley(cue, intensity: level)
            cache[key] = rendered
            return rendered
        }
        let variant=cue == .step ? abs(value)%2:cue == .babble ? abs(value)%9:cue == .land ? min(1,max(0,value)):0
        let key=cue.rawValue+":"+String(variant)
        let variable=[ClawdSoundCue.squeak,.babble,.blub].contains(cue)
        if !variable,let samples=cache[key] { return samples }
        let args:[Any]
        switch cue {
        case .step:args=[false,variant]
        case .land:args=[variant>0]
        case .babble:args=[String(UnicodeScalar(variant)!)]
        default:args=[]
        }
        let events=context?.objectForKeyedSubscript("ClawdSoundRecipes")?.call(withArguments:[cue.upstreamName,args]).toArray() as? [[String:Any]] ?? []
        let rate=22050.0
        let duration=events.map { ($0["at"] as? Double ?? 0)+($0["dur"] as? Double ?? 0.1) }.max() ?? 0
        var result=[Float](repeating:0,count:Int(ceil(min(2,max(0,duration))*rate)))
        var random:UInt32=17321
        for event in events {
            func number(_ key:String,_ fallback:Double)->Double { (event[key] as? NSNumber)?.doubleValue ?? fallback }
            let noise=event["kind"] as? String == "noise",type=event["type"] as? String ?? (noise ? "bandpass":"sine")
            let f0=number("f0",440),f1=number("f1",f0),dur=number("dur",0.1),at=number("at",0),vol=number("vol",0.2)
            let attack=max(0.00001,number("attack",noise ? 0.01:0.005)),vib=number("vib",0),vibRate=number("vibRate",0),cutoff=number("filter",0)
            var phase=0.0,filter=Biquad()
            let start=Int(at*rate),count=Int(dur*rate)
            for i in 0..<count where start+i<result.count {
                let t=Double(i)/rate,p=min(1,t/dur),frequency=f0*pow(max(20,f1)/max(20,f0),p)
                let signal:Double
                if noise {
                    random ^= random << 13;random ^= random >> 17;random ^= random << 5
                    signal=Double(random)/Double(UInt32.max)*2-1
                    if i%32==0 { filter.configure(type:type,frequency:frequency,q:number("q",1),rate:rate) }
                } else {
                    phase += (frequency+vib*sin(t*2 * .pi*vibRate))/rate
                    switch type {
                    case "triangle":signal=2 / .pi*asin(sin(phase*2 * .pi))
                    case "square":signal=sin(phase*2 * .pi)>=0 ? 1:-1
                    case "sawtooth":signal=2*(phase-floor(phase+0.5))
                    default:signal=sin(phase*2 * .pi)
                    }
                    if i==0,cutoff>0 { filter.configure(type:"lowpass",frequency:cutoff,q:0.707,rate:rate) }
                }
                let shaped=noise || cutoff>0 ? filter.process(signal):signal
                let envelope=t<attack ? 0.0001*pow(max(0.0001,vol)/0.0001,min(1,t/attack)):max(0.0001,vol)*pow(0.0001/max(0.0001,vol),min(1,(t-attack)/max(0.00001,dur-attack)))
                result[start+i] += Float(shaped*envelope)
            }
        }
        result=result.map { min(0.85,max(-0.85,$0)) };if !variable { cache[key]=result };return result
    }
    private static func nativeFoley(_ cue: ClawdSoundCue, intensity: Int) -> [Float] {
        let boost = 1.0 + Double(intensity) * 0.22
        switch cue {
        case .petTouch:
            // Soft felt/cushion compress on press.
            return ClaudeUIAudio.mix(duration: 0.038, sampleRate: 22050, layers: [
                .tone(at: 0, dur: 0.032, f0: 215, f1: 145, vol: 0.14, attack: 0.0025, cutoff: 760),
                .noise(at: 0, dur: 0.015, cutoff: 700, q: 1.1, vol: 0.035, attack: 0.002)
            ])
        case .petHop:
            // Light, springy organic hop (pitch lifts gently with combo intensity).
            let pitch = 1.0 + Double(intensity) * 0.10
            return ClaudeUIAudio.mix(duration: 0.088, sampleRate: 22050, layers: [
                .tone(at: 0, dur: 0.078, f0: 245 * pitch, f1: 425 * pitch, vol: 0.16, attack: 0.004, cutoff: 980)
            ])
        case .petBounce:
            // Velocity-scaled warm rubbery floor/wall thud.
            let pitch = 1.0 + Double(intensity) * 0.08
            return ClaudeUIAudio.mix(duration: 0.082, sampleRate: 22050, layers: [
                .tone(at: 0, dur: 0.070, f0: 175 * pitch, f1: 86, vol: min(0.28, 0.17 * boost), attack: 0.002, cutoff: 640),
                .noise(at: 0, dur: 0.024, cutoff: 580, q: 1.0, vol: min(0.11, 0.055 * boost), attack: 0.002)
            ])
        case .petStroke:
            // Whisper-quiet warm petting brush/purr murmur.
            return ClaudeUIAudio.mix(duration: 0.072, sampleRate: 22050, layers: [
                .tone(at: 0, dur: 0.064, f0: 230, f1: 265, vol: 0.085, attack: 0.012, cutoff: 680),
                .noise(at: 0.004, dur: 0.052, cutoff: 540, q: 1.8, vol: 0.038, attack: 0.012)
            ])
        case .petDockSnap:
            // Warm two-step wooden latch when landing back on the Code dock.
            return ClaudeUIAudio.mix(duration: 0.090, sampleRate: 22050, layers: [
                .tone(at: 0, dur: 0.040, f0: 290, f1: 195, vol: 0.15, attack: 0.002, cutoff: 820),
                .tone(at: 0.028, dur: 0.054, f0: 455, f1: 520, vol: 0.12, attack: 0.003, cutoff: 1180)
            ])
        case .petNudge:
            // Soft marimba micro-tick on scroll nudge.
            return ClaudeUIAudio.mix(duration: 0.036, sampleRate: 22050, layers: [
                .tone(at: 0, dur: 0.028, f0: 470, f1: 410, vol: 0.11, attack: 0.0015, cutoff: 1120)
            ])
        default:
            return []
        }
    }
    private struct Biquad {
        var b0=1.0,b1=0.0,b2=0.0,a1=0.0,a2=0.0,x1=0.0,x2=0.0,y1=0.0,y2=0.0
        mutating func configure(type:String,frequency:Double,q:Double,rate:Double) {
            let w=2 * .pi*min(rate*0.45,max(20,frequency))/rate,c=cos(w),alpha=sin(w)/(2*max(0.1,q)),a0=1+alpha
            switch type {
            case "highpass":b0=(1+c)/2;b1 = -(1+c);b2=b0
            case "lowpass":b0=(1-c)/2;b1=1-c;b2=b0
            default:b0=alpha;b1=0;b2 = -alpha
            }
            b0 /= a0;b1 /= a0;b2 /= a0;a1 = -2*c/a0;a2=(1-alpha)/a0
        }
        mutating func process(_ x:Double)->Double {
            let y=b0*x+b1*x1+b2*x2-a1*y1-a2*y2
            x2=x1;x1=x;y2=y1;y1=y;return y
        }
    }
}
