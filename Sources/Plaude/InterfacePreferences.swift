import AppKit
import SwiftUI

/// One live settings object drives the window, native controls and transcript.
/// Separate AppStorage wrappers could refresh an overlay before its presenter.
@MainActor final class InterfacePreferences: ObservableObject {
    private let defaults: UserDefaults
    @Published var appearance: String { didSet { defaults.set(appearance, forKey: "appearance"); applyAppearance() } }
    @Published var conversationFont: String { didSet { defaults.set(conversationFont, forKey: "conversationFont") } }
    @Published var textSize: String { didSet { defaults.set(textSize, forKey: "transcriptTextSize") } }
    @Published var motion: String { didSet { defaults.set(motion, forKey: "motion") } }
    @Published var desktopClawdEnabled: Bool { didSet { defaults.set(desktopClawdEnabled, forKey: "desktopClawdEnabled") } }
    @Published var desktopClawdDetached: Bool { didSet { defaults.set(desktopClawdDetached, forKey: "desktopClawdDetached") } }
    let desktopClawdRoams = true
    @Published var desktopClawdMini: Bool { didSet { defaults.set(desktopClawdMini, forKey: "desktopClawdMini") } }
    @Published var desktopClawdScale: Double { didSet { defaults.set(desktopClawdScale, forKey: "desktopClawdScale") } }
    @Published var clawdStatusBubbles: Bool { didSet { defaults.set(clawdStatusBubbles, forKey: "clawdStatusBubbles") } }
    @Published var interfaceSounds: Bool { didSet { defaults.set(interfaceSounds, forKey: "interfaceSounds"); applyInterfaceAudio() } }
    @Published var interfaceVolume: Double { didSet { defaults.set(interfaceVolume, forKey: "interfaceVolume"); applyInterfaceAudio() } }
    func applyInterfaceAudio() {
        ClaudeUIAudio.shared.configure(enabled: interfaceSounds, volume: interfaceVolume)
    }
    @Published var clawdSounds: Bool { didSet { defaults.set(clawdSounds, forKey: "clawdSounds") } }
    @Published var clawdVoice: Bool { didSet { defaults.set(clawdVoice, forKey: "clawdVoice") } }
    @Published var clawdMovementSounds: Bool { didSet { defaults.set(clawdMovementSounds, forKey: "clawdMovementSounds") } }
    @Published var clawdSoundVolume: Double { didSet { defaults.set(clawdSoundVolume, forKey: "clawdSoundVolume") } }
    @Published var clawdVoicePitch: Double { didSet { defaults.set(clawdVoicePitch, forKey: "clawdVoicePitch") } }
    @Published var clawdVoiceRate: Double { didSet { defaults.set(clawdVoiceRate, forKey: "clawdVoiceRate") } }
    @Published var clawdBubbleSpeed: Double { didSet { defaults.set(clawdBubbleSpeed, forKey: "clawdBubbleSpeed") } }
    @Published var clawdCallTopics: Bool { didSet { defaults.set(clawdCallTopics, forKey:"clawdCallTopics") } }
    @Published private var clawdCallWardrobe: [String: String] {
        didSet { defaults.set(clawdCallWardrobe, forKey: "clawdCallWardrobe") }
    }
    @Published var companionSelectionEnabled: Bool { didSet { defaults.set(companionSelectionEnabled, forKey: "companionSelectionEnabled") } }
    @Published var companionTranslationLanguage: String { didSet { defaults.set(companionTranslationLanguage, forKey: "companionTranslationLanguage") } }
    var requestCompanionSelectionAccess: (() -> Void)?
    var revealCompanionSettings: (() -> Void)?
    @Published var companionWakeEnabled: Bool { didSet { defaults.set(companionWakeEnabled, forKey: "companionWakeEnabled") } }
    @Published var companionWakePhrase: String { didSet { defaults.set(companionWakePhrase, forKey: "companionWakePhrase") } }
    @Published var companionWakeError: String?
    @Published var companionWakeReply: String { didSet { defaults.set(companionWakeReply,forKey:"companionWakeReply") } }
    @Published var companionWakeCooldown: Double { didSet { defaults.set(companionWakeCooldown,forKey:"companionWakeCooldown") } }
    @Published var companionWakeStability: Double { didSet { defaults.set(companionWakeStability,forKey:"companionWakeStability") } }
    @Published var companionWakeMinimumLevel: Double { didSet { defaults.set(companionWakeMinimumLevel,forKey:"companionWakeMinimumLevel") } }
    @Published var companionInterjectWords: String { didSet { defaults.set(companionInterjectWords,forKey:"companionInterjectWords") } }
    @Published var companionDismissWords: String { didSet { defaults.set(companionDismissWords,forKey:"companionDismissWords") } }
    @Published var companionDismissReply: String { didSet { defaults.set(companionDismissReply,forKey:"companionDismissReply") } }
    @Published var companionIdleSeconds: Double { didSet { defaults.set(companionIdleSeconds,forKey:"companionIdleSeconds") } }
    @Published var companionHoverActions: [String] { didSet { defaults.set(companionHoverActions,forKey:"companionHoverActions") } }
    @Published var desktopClawdShortcutsAvailable = true
    var resetDesktopClawdPosition: (() -> Void)?
    var previewDesktopClawdSound: (() -> Void)?
    var startClawdCall: (() -> Void)?
    var startComposerCall: (() -> Void)?
    var clawdDockAnchorChanged: ((NSView, ClawdRole, Bool, Bool, (() -> Void)?) -> Void)?
    @Published var clawdDropTargetActive = false
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = defaults.string(forKey: "appearance") ?? "system"
        conversationFont = defaults.string(forKey: "conversationFont") ?? "serif"
        textSize = defaults.string(forKey: "transcriptTextSize") ?? "medium"
        motion = defaults.string(forKey:"motion") == "reduced" ? "reduced" : "system"
        desktopClawdEnabled = defaults.object(forKey: "desktopClawdEnabled") as? Bool ?? true
        desktopClawdDetached = defaults.bool(forKey: "desktopClawdDetached")
        desktopClawdMini = defaults.bool(forKey: "desktopClawdMini")
        let scale = defaults.double(forKey: "desktopClawdScale")
        desktopClawdScale = scale.isFinite && scale >= 0.7 && scale <= 1.6 ? scale : 1
        clawdStatusBubbles = defaults.object(forKey: "clawdStatusBubbles") as? Bool ?? true
        interfaceSounds = defaults.object(forKey: "interfaceSounds") as? Bool ?? true
        interfaceVolume = number("interfaceVolume", 0.76, 0...1)
        clawdSounds = defaults.object(forKey: "clawdSounds") as? Bool ?? true
        clawdVoice = defaults.object(forKey: "clawdVoice") as? Bool ?? true
        clawdMovementSounds = defaults.object(forKey: "clawdMovementSounds") as? Bool ?? true
        func number(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            guard let value = defaults.object(forKey: key) as? Double, value.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, value))
        }
        clawdSoundVolume = number("clawdSoundVolume", 0.35, 0...1)
        clawdVoicePitch = number("clawdVoicePitch", 400, 200...700)
        clawdVoiceRate = number("clawdVoiceRate", 13, 6...20)
        clawdBubbleSpeed = number("clawdBubbleSpeed", 1, 0.5...2)
        clawdCallTopics = defaults.object(forKey:"clawdCallTopics") as? Bool ?? true
        clawdCallWardrobe = defaults.dictionary(forKey: "clawdCallWardrobe") as? [String: String] ?? [:]
        companionSelectionEnabled = defaults.object(forKey: "companionSelectionEnabled") as? Bool ?? true
        companionTranslationLanguage = defaults.string(forKey: "companionTranslationLanguage") == "en" ? "en" : "zh"
        companionWakeEnabled = defaults.bool(forKey: "companionWakeEnabled")
        companionWakePhrase = defaults.string(forKey: "companionWakePhrase") ?? ClawdWakePhrase.defaultValue
        companionWakeReply = defaults.string(forKey:"companionWakeReply") ?? "我在呢"
        companionWakeCooldown = number("companionWakeCooldown",1.5,0.5...5)
        companionWakeStability = number("companionWakeStability",0.16,0...0.5)
        companionWakeMinimumLevel = number("companionWakeMinimumLevel",0,0...0.05)
        companionInterjectWords = defaults.string(forKey:"companionInterjectWords") ?? "小 C，小西"
        companionDismissWords = defaults.string(forKey:"companionDismissWords") ?? "你退下吧，退下吧"
        companionDismissReply = defaults.string(forKey:"companionDismissReply") ?? ""
        companionIdleSeconds = number("companionIdleSeconds",30,0...600)
        let hover=defaults.stringArray(forKey:"companionHoverActions") ?? ["chat","dictation"]
        var seen=Set<String>()
        companionHoverActions=Array(hover.filter{["chat","dictation","voice","capture","history","sound","main"].contains($0) && seen.insert($0).inserted}.prefix(6))
    }
    var colorScheme: ColorScheme? { appearance == "system" ? nil : appearance == "dark" ? .dark : .light }
    func callOutfit(for role: CompanionCallCharacter) -> ClawdCallOutfit {
        clawdCallWardrobe[role.rawValue].flatMap(ClawdCallOutfit.init(rawValue:)) ?? .casual
    }
    func setCallOutfit(_ outfit: ClawdCallOutfit, for role: CompanionCallCharacter) {
        guard outfit != callOutfit(for: role) else { return }
        clawdCallWardrobe[role.rawValue] = outfit.rawValue
    }
    var bodySize: CGFloat { textSize == "small" ? 14 : textSize == "large" ? 18 : 16 }
    func applyAppearance() {
        let resolved: NSAppearance? = appearance == "system" ? nil : NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        NSApp.appearance = resolved
        for window in NSApp.windows { window.appearance = resolved; window.contentView?.needsDisplay = true }
    }
}
