import Foundation

/// Native confidence belongs to this utterance. A preceding language must not
/// veto a better current transcript, especially after an English-to-Chinese turn.
/// Cross-locale scores remain imperfect; retain all native candidates for probes.
enum SpeechLanguageDecision {
    struct Candidate {
        let identifier: String
        let text: String
        let confidence: Double
    }
    struct Choice { let index: Int }

    static func meanConfidence(_ samples: [(value: Double, weight: Double)]) -> Double {
        let valid = samples.filter { $0.value.isFinite && $0.weight.isFinite && $0.weight > 0 }
        let weight = valid.reduce(0) { $0 + $1.weight }
        return weight > 0 ? valid.reduce(0) { $0 + $1.value * $1.weight } / weight : 0
    }
    static func choose(_ candidates: [Candidate]) -> Choice? {
        let spoken = candidates.enumerated().filter {
            !$0.element.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard var best = spoken.first else { return nil }
        for row in spoken.dropFirst()
        where row.element.confidence.isFinite && row.element.confidence > best.element.confidence {
            best = row
        }
        return Choice(index: best.offset)
    }
}
