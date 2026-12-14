import Foundation

/// Matches a single recognition segment against user-selected wake phrases.
/// Variants resolve exact text rather than similarly pronounced names.
enum CallWakeWords {
    /// Piri: wake targets come from the configured dictionary (one "piri" entry by default).
    private static func characterIDs(_ phrases: [String: String]) -> [String] {
        phrases.isEmpty ? ["piri"] : phrases.keys.sorted()
    }
    private static let locale = Locale(identifier: "zh_CN")
    private static let simplified = StringTransform("Traditional-Simplified")
    private static let standaloneAliases: Set<String> = [
        "hiprey", "hipray", "hipi", "hipie", "hipea", "hipe", "hipery", "hiperry", "hipyro", "heypyro"
    ]
    private static let piriFinalVowels: [String: String] = [
        "hipiri": "Hi Piro", "heypiri": "Hey Piro", "嗨piri": "嗨 Piro", "嘿piri": "嘿 Piro",
        "嗨皮瑞": "嗨皮罗", "嘿皮瑞": "嘿皮罗", "海皮瑞": "海皮罗", "嗨皮里": "嗨皮罗", "嘿皮里": "嘿皮罗"
    ]

    static func defaultPhrase(for characterID: String) -> String {
        switch characterID {
        case "yukino": "雪乃雪乃"
        case "yui": "结衣结衣"
        case "iroha": "彩羽彩羽"
        case "piri": PiriWakePhrases.defaultList
        default: ""
        }
    }

    static func hints(for phrases: [String: String]) -> [String] {
        var seen = Set<String>()
        return configured(phrases).compactMap { phrase in
            seen.insert(phrase.key).inserted ? phrase.spoken : nil
        }
    }

    static func match(_ text: String, phrases: [String: String]) -> String? {
        let transcript = Transcript(text)
        guard !transcript.text.isEmpty else { return nil }
        var rank = (exact: 0, length: 0)
        var matchingCharacters = Set<String>()
        for phrase in configured(phrases) {
            guard phrase.characterID == "piri" ? transcript.matchesWake(phrase.key) : transcript.contains(phrase.key)
            else { continue }
            let candidate = (exact: transcript.text == phrase.key ? 1 : 0, length: phrase.key.count)
            if candidate > rank {
                rank = candidate
                matchingCharacters = [phrase.characterID]
            } else if candidate == rank {
                matchingCharacters.insert(phrase.characterID)
            }
        }
        return matchingCharacters.count == 1 ? matchingCharacters.first : nil
    }

    /// Wake decoders use the same leading-phrase and punctuation rules as the listener.
    static func matchesLeading(_ text: String, hints: [String]) -> Bool {
        let transcript = Transcript(text)
        return hints.contains { hint in
            let key = Transcript(hint).text
            return !key.isEmpty && transcript.matchesWake(key)
        }
    }

    static func alternativeKey(_ spoken: String, isLastPiece: Bool) -> String? {
        let transcript = Transcript(spoken)
        guard !transcript.hasSentenceBoundary(includingEnd: !isLastPiece) else { return nil }
        return transcript.text
    }

    private struct Phrase {
        let characterID: String
        let spoken: String
        let key: String
    }

    private static func configured(_ phrases: [String: String]) -> [Phrase] {
        return characterIDs(phrases).flatMap { id -> [Phrase] in
            let selected = aliases(in: phrases[id] ?? defaultPhrase(for: id))
            var seen: Set<String> = []
            func register(_ phrase: String) -> Phrase? {
                let key = Transcript(phrase).text
                guard !key.isEmpty, seen.insert(key).inserted else { return nil }
                return Phrase(characterID: id, spoken: phrase, key: key)
            }
            let registered = selected.compactMap(register)
            guard id == "piri" else { return registered }
            // Keep the selected greetings and names in a custom list while
            // recognizing the other pronunciation of the Piri name.
            let pronounced = registered.compactMap { piriFinalVowels[$0.key] }.compactMap(register)
            return registered + pronounced
        }
    }

    private static func aliases(in input: String) -> [String] {
        // A comma after a greeting can be spoken punctuation. Keep "Hi, Prey"
        // together instead of turning "Hi" and "Prey" into separate triggers.
        let separators = CharacterSet(charactersIn: ";；").union(.newlines)
        let commas = CharacterSet(charactersIn: ",，")
        let greetings: Set<String> = ["hi", "hey", "嗨", "嘿", "海"]
        return input.components(separatedBy: separators).flatMap { group in
            let parts = group.components(separatedBy: commas).map { $0.trimmingCharacters(in: .whitespaces) }
            var result: [String] = []
            var index = 0
            while index < parts.count {
                let part = parts[index]
                if greetings.contains(Transcript(part).text), index + 1 < parts.count {
                    let name = parts[index + 1]
                    let words = name.split(whereSeparator: \.isWhitespace)
                    let isName = words.count == 1
                        || (!words.isEmpty && words.allSatisfy { $0.count == 1 && $0.first?.isASCII == true })
                    if isName, !greetings.contains(Transcript(name).text) {
                        result.append(part + " " + name)
                        index += 2
                        continue
                    }
                }
                if !part.isEmpty { result.append(part) }
                index += 1
            }
            return result
        }
    }

    private struct Transcript {
        var text = ""
        // Retain token boundaries while folding punctuation out of the phrase.
        private var wordBreaks = Set<Int>()
        private var sentenceBreaks = Set<Int>()

        init(_ source: String) {
            let value = source.applyingTransform(CallWakeWords.simplified, reverse: false) ?? source
            let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                       locale: CallWakeWords.locale)
                // Recognizers sometimes punctuate the initialism P.I. instead of writing PI.
                .replacingOccurrences(of: #"\b([a-z])\.(?=[a-z](?:\.|\b))"#, with: "$1", options: .regularExpression)
            var count = 0
            for letter in folded {
                if letter.isLetter || letter.isNumber {
                    text.append(letter)
                    count += 1
                } else {
                    wordBreaks.insert(count)
                    if ".!?。！？;；".contains(letter) || letter.isNewline { sentenceBreaks.insert(count) }
                }
            }
        }

        func hasSentenceBoundary(includingEnd: Bool) -> Bool {
            sentenceBreaks.contains { $0 > 0 && (includingEnd || $0 < text.count) }
        }

        func matchesWake(_ phrase: String) -> Bool {
            // Some sound-alikes are ordinary words. Distinctive Piri/Piro names
            // can wake at the start of a longer spoken request.
            if CallWakeWords.standaloneAliases.contains(phrase), text != phrase { return false }
            guard text.hasPrefix(phrase) else { return false }
            let end = text.index(text.startIndex, offsetBy: phrase.count)
            return !splitsLatinWord(at: end) && !sentenceBreaks.contains { $0 > 0 && $0 < phrase.count }
        }

        func contains(_ phrase: String) -> Bool {
            var start = text.startIndex
            while let range = text.range(of: phrase, options: .literal, range: start..<text.endIndex) {
                let left = range.lowerBound
                let right = range.upperBound
                if !splitsLatinWord(at: left), !splitsLatinWord(at: right) { return true }
                start = text.index(after: left)
            }
            return false
        }

        private func splitsLatinWord(at index: String.Index) -> Bool {
            guard index != text.startIndex, index != text.endIndex,
                  text[text.index(before: index)].isASCII, text[index].isASCII else { return false }
            return !wordBreaks.contains(text.distance(from: text.startIndex, to: index))
        }
    }
}
