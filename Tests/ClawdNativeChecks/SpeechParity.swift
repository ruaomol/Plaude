import Foundation
import JavaScriptCore
import PiKit

@main struct SpeechParityChecks {
    static func main() throws {
        let js=JSContext()!
        js.evaluateScript(try String(contentsOfFile:"Tests/ClawdNativeChecks/Fixtures/CoopanionVoiceClock.js",encoding:.utf8))
        js.evaluateScript("var voice = new VoiceClock(); voice.reset(0);")
        var native=ClawdVoiceClock();native.reset(0)
        let marks=["",",","，","。","！","…","~","；","、"]
        var dropped=0,overlap=0,previousEnd=0.0
        for i in 0..<2000 {
            let now=Double(i)*0.03,rate=Double(10+i%9),length=Double(5+i%17)/100
            if i%47==0 { native.reset(now);js.evaluateScript("voice.reset(\(now))") }
            let mark=marks[(i/11)%marks.count]
            if !mark.isEmpty { native.mark(Character(mark));js.evaluateScript("voice.mark('\(mark)')") }
            let weak=i%3==0,final=i%13>10
            let n=native.place(now:now,weak:weak,final:final,rate:rate,length:length)
            let v=js.evaluateScript("voice.place(\(now),{weak:\(weak),final:\(final)},\(rate),\(length))")!
            if v.isNull { precondition(n==nil);dropped += 1 }
            else { precondition(n != nil && abs(n!-v.toDouble())<0.00001,"Native voice clock diverged from original Coopanion JS at \(i)");if n!<previousEnd { overlap += 1 };previousEnd=n!+length }
            precondition(js.exception == nil)
        }
        precondition(dropped>0 && overlap>0)
        print("PASS: 2,000 voice-clock events match original Coopanion JavaScript, including overlap, punctuation gaps, lag dropping and clock resets")
    }
}
