import Foundation

/// Trimmed from Oregairu Service: only the pieces that `DesktopMusicEvidence`
/// (reused verbatim) depends on. Piri has no NetEase daily-recommendation flow.
struct DesktopDailyRecommendation {
    struct Song: Equatable {
        let title: String
        let artist: String

        var label: String { "《\(title)》— \(artist)" }
    }

    static func hasJapaneseScript(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            (0x3041...0x3096).contains($0.value) || (0x30A1...0x30FA).contains($0.value)
                || (0xFF66...0xFF9D).contains($0.value)
        }
    }
}
