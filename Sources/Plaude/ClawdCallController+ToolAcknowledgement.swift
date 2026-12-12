import Foundation
import PiKit
import NaturalLanguage

/// A local audio courtesy for a real, user-owned tool turn. This never decides
/// whether to run a task, edits the transcript, or reports that work succeeded.
struct ClawdToolAcknowledgement {
    private var lastTurn = ""
    private var lastAt = -Double.infinity
    private var selection = 0
    private(set) var language: String

    init(language: String) { self.language = language }

    static func phrases(for language: String) -> [String] {
        switch language {
        case "en": return ["On it.", "One moment."]
        case "ja": return ["やってみるね。", "確認するね。"]
        default: return ["我来弄。", "我看看。"]
        }
    }

    /// Generated from the pinned Coopanion phonemes.js + its dictionaries.
    /// These are pronunciation units, not a second voice or rendered PCM.
    /// The native check compares them to the production phonemizer so a bank
    /// upgrade cannot silently leave these short cached phrases out of date.
    static func prepared(_ phrase: String, language: String) -> [ClawdSpeechUnit]? {
        let values: [(Int, String, Int, Bool)]
        switch (language, phrase) {
        case ("zh", "我来弄。"): values = [(0,"wo",3,false),(1,"lai",2,false),(2,"nong",4,false)]
        case ("zh", "我看看。"): values = [(0,"wo",3,false),(1,"kan",4,false),(2,"kan",4,false)]
        case ("en", "On it."): values = [(0,"an",0,true),(3,"yi",0,true)]
        case ("en", "One moment."): values = [(0,"wen",0,true),(4,"mou",0,true),(6,"men",0,false)]
        case ("ja", "やってみるね。"): values = [(0,"ya",0,false),(2,"te",0,false),(3,"mi",0,false),(4,"lu",0,false),(5,"nei",0,false)]
        case ("ja", "確認するね。"): values = [(0,"ka",0,false),(0,"ku",0,false),(1,"nin",0,false),(2,"su",0,false),(3,"lu",0,false),(4,"nei",0,false)]
        default: return nil
        }
        return values.enumerated().map { index, value in
            .init(at: value.0, key: value.1, tone: value.2, stress: value.3, weak: false,
                  position: index, count: values.count, ending: language == "en" ? "." : "。", language: language)
        }
    }

    mutating func userSpoke(_ text: String) {
        let words = text.split(whereSeparator: \.isWhitespace)
        // An isolated app name/short confirmation is weak language evidence;
        // retain this conversation's language rather than guessing from it.
        if words.count <= 1, text.utf16.count < 20,
           text.unicodeScalars.allSatisfy({ $0.isASCII }) { return }
        switch NLLanguageRecognizer.dominantLanguage(for: text) {
        case .japanese: language = "ja"
        case .english: language = "en"
        case .simplifiedChinese, .traditionalChinese: language = "zh"
        case nil: break
        default: language = "" // No courtesy is better than the wrong language.
        }
    }

    func candidate(turn: String, at time: Double) -> String? {
        guard ["zh", "en", "ja"].contains(language), !turn.isEmpty, turn != lastTurn, time - lastAt >= 30 else { return nil }
        let phrases = Self.phrases(for: language)
        return phrases[selection % phrases.count]
    }

    mutating func didPlay(turn: String, at time: Double) {
        lastTurn = turn; lastAt = time; selection &+= 1
    }

    static func isOperation(_ item: TranscriptItem) -> Bool {
        // Pi' real tool.start omits status, which the existing transcript
        // projects as pending. Permission/question ownership is checked by the
        // controller separately; requiring in_progress would miss real work.
        guard item.kind == .tool, item.isToolPending else { return false }
        switch item.toolName {
        case "desktop_action", "media_playback": return true
        case "desktop_app": return !["list_windows", "list_running"].contains(item.input["action"].string)
        case "computer_use":
            return ["launch_app", "focus_app", "click", "double_click", "type", "key", "drag", "scroll", "set_value"].contains(item.input["action"].string)
        case "agent_desktop":
            return ["launch", "click", "right-click", "type", "set-value", "select", "scroll", "scroll-to"].contains(item.input["command"].string)
        case "ego_browser": return item.input["action"].string != "close"
        case "terminal", "bash", "execute", "run_command", "execute_code", "web_search", "web_extract", "image_generate", "start_background_task": return true
        default: return false
        }
    }
}
