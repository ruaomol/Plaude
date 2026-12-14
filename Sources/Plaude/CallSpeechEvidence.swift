import Foundation

/// RMS starts capture, not an interruption. Require a sustained acoustic span
/// plus the system detector or actual recognized words before taking the turn.
struct CallSpeechEvidence {
    static let minimumVoiceSeconds = 0.25
    private var voiced = 0.0
    private var quiet = 0.0
    private(set) var longestVoice = 0.0
    private(set) var hasWords = false
    private(set) var detectorReportedSpeech = false
    private(set) var admitted = false

    mutating func observe(voiced: Bool, seconds: Double) {
        guard seconds.isFinite, seconds > 0 else { return }
        if voiced {
            self.voiced += seconds; quiet = 0
            longestVoice = max(longestVoice, self.voiced)
        } else {
            quiet += seconds
            if quiet >= 0.10 { self.voiced = 0 }
        }
    }
    mutating func recognize(_ text: String) {
        hasWords = text.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }
    mutating func detect(_ speech: Bool) {
        detectorReportedSpeech = detectorReportedSpeech || speech
    }
    var hasAcousticSpeech: Bool { longestVoice >= Self.minimumVoiceSeconds }
    // Short words may still produce a final. Pausing a speaking
    // assistant requires the stronger, sustained evidence below.
    var canFinalize: Bool {
        hasAcousticSpeech || (longestVoice >= 0.12 && (hasWords || detectorReportedSpeech))
    }
    mutating func takeStart() -> Bool {
        guard !admitted, hasAcousticSpeech, hasWords || detectorReportedSpeech else { return false }
        admitted = true
        return true
    }
}
