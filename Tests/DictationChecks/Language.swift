import Foundation

@main struct LanguageDecisionChecks {
    static func main() {
        typealias Candidate=SpeechLanguageDecision.Candidate
        // Current English, Chinese and Japanese utterances are independent: a
        // strong previous language can no longer veto the following language.
        let lanes=["en_US","zh_CN","ja_JP","zh_CN"]
        for language in lanes {
            let samples=[Candidate(identifier:"zh_CN",text:"当前中文候选",confidence:language == "zh_CN" ? 0.82:0.63),
                         Candidate(identifier:"en_US",text:"current English candidate",confidence:language == "en_US" ? 0.83:0.61),
                         Candidate(identifier:"ja_JP",text:"現在の日本語候補",confidence:language == "ja_JP" ? 0.81:0.59)]
            let chosen=SpeechLanguageDecision.choose(samples)!
            precondition(samples[chosen.index].identifier==language)
        }
        let mean=SpeechLanguageDecision.meanConfidence([(0.99,1),(0.1,19)])
        precondition(abs(mean-0.1445)<0.0001,"One high-confidence word dominated a whole sentence")
        precondition(SpeechLanguageDecision.meanConfidence([(.nan,3),(0.8,1)])==0.8)
        precondition(SpeechLanguageDecision.choose([Candidate(identifier:"en",text:"  ",confidence:1)])==nil)
        let tie=[Candidate(identifier:"zh",text:"你好",confidence:0),Candidate(identifier:"en",text:"hello",confidence:0)]
        precondition(SpeechLanguageDecision.choose(tie)?.index==0)
        print("PASS: independent utterances, weighted native confidence, blank/no-score candidates; no stale language lock")
    }
}
