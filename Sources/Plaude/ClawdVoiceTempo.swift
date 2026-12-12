import Foundation

/// Bank units are syllables/morae, not display characters. Keep the Chinese
/// cadence and give English/Japanese their own spacing without lowering pitch.
/// Classify each source run so mixed replies do not inherit one global speed.
enum ClawdVoiceTempo {
    static func multiplier(for language: String) -> Double {
        if language.hasPrefix("en") { return 0.55 }
        if language.hasPrefix("ja") { return 0.52 }
        return 1
    }
    static func rate(_ base: Double, language: String) -> Double {
        base * multiplier(for: language)
    }
    static func language(at offset: Int, utf16: [UInt16], fallback: String) -> String {
        guard utf16.indices.contains(offset) else { return fallback }
        let value = utf16[offset]
        if (65...90).contains(value) || (97...122).contains(value) { return "en" }
        if (0x3040...0x30FF).contains(value) || (0x31F0...0x31FF).contains(value) { return "ja" }
        if (0x3400...0x9FFF).contains(value) || (0xF900...0xFAFF).contains(value) { return fallback == "ja" ? "ja" : "zh" }
        return fallback
    }
}
