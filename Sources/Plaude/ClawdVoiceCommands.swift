import Foundation
import SwiftUI

enum ClawdVoiceCommands {
    static func phrases(_ value:String) -> [String] {
        value.components(separatedBy:CharacterSet(charactersIn:"\n,，;；")).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
    }
    static func normalized(_ value:String,phonetic:Bool=false) -> String {
        let latin=phonetic ? value.applyingTransform(.toLatin,reverse:false) ?? value:value
        let folded=latin.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:Locale(identifier:"zh_CN"))
        return String(folded.unicodeScalars.filter{CharacterSet.alphanumerics.contains($0)})
    }
    static func matches(_ text:String,phrases:String,contains:Bool=false) -> Bool {
        for phrase in self.phrases(phrases) {
            for phonetic in [false,true] {
                let value=normalized(text,phonetic:phonetic),key=normalized(phrase,phonetic:phonetic)
                if !key.isEmpty && (contains ? value.contains(key):value == key) { return true }
            }
        }
        return false
    }
}

/// Voice wake is an entry point for Little C, not a character selector.
enum ClawdWakePhrase {
    static let defaultValue = "你好小 C"

    static func hints(_ configured: String) -> [String] {
        let phrases = ClawdVoiceCommands.phrases(configured)
        return phrases == [defaultValue] ? phrases + ["小 C 小 C"] : phrases
    }

    static func matches(_ text: String, configured: String) -> Bool {
        let spoken = simplify(text)
        return hints(configured).contains { phrase in
            ClawdVoiceCommands.matches(spoken, phrases: simplify(phrase), contains: true)
        }
    }

    static func simplify(_ value: String) -> String {
        value.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? value
    }
}

struct ClawdVoiceSettings: View {
    @ObservedObject var preferences: InterfacePreferences
    @Environment(\.locale) private var locale
    private func text(_ value: String) -> String { InterfaceLanguage.text(value, locale: locale.identifier) }
    var body: some View {
        VStack(spacing: 0) {
            ClawdSettingsDisclosure("语音口令", id: "companion.settings.voiceCommands") {
                if preferences.companionWakeEnabled {
                    ClawdSettingsRow("唤醒回复") { ClawdSettingsEntry("唤醒回复", value: $preferences.companionWakeReply) }
                }
                ClawdSettingsRow("打断口令") { ClawdSettingsEntry("打断口令", value: $preferences.companionInterjectWords) }
                ClawdSettingsRow("收起口令") { ClawdSettingsEntry("收起口令", value: $preferences.companionDismissWords) }
                ClawdSettingsRow("收起回复") { ClawdSettingsEntry("收起回复", value: $preferences.companionDismissReply) }
            }
            if preferences.companionWakeEnabled {
                ClawdSettingsDisclosure("唤醒微调", id: "companion.settings.wakeTuning") {
                    ClawdSettingsRow("唤醒间隔") {
                        ClawdSettingsSlider("唤醒间隔", value: $preferences.companionWakeCooldown, range: 0.5...5,
                            display: String(format: "%.1f", preferences.companionWakeCooldown) + " " + text("秒"))
                    }
                    ClawdSettingsRow("响应等待") {
                        ClawdSettingsSlider("响应等待", value: $preferences.companionWakeStability, range: 0...0.5,
                            display: String(format: "%.2f", preferences.companionWakeStability) + " " + text("秒"))
                    }
                    ClawdSettingsRow("背景音过滤") {
                        ClawdSettingsSlider("背景音过滤", value: $preferences.companionWakeMinimumLevel, range: 0...0.05,
                            display: String(format: "%.0f%%", preferences.companionWakeMinimumLevel * 2000))
                    }
                }
            }
        }
    }
}
