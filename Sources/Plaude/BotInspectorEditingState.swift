import Foundation
import Combine
import PiKit

/// AppStore-owned inspector drafts and mutation identities. Views only bind
/// this state; a stale picker or editor cannot follow a newly selected Bot.
@MainActor final class BotInspectorEditingState: ObservableObject {
    enum Field: String, CaseIterable {
        case role, instructions, memory, piModel
        var title: String {
            switch self {
            case .role: "职责"
            case .instructions: "工作约定"
            case .memory: "记忆"
            case .piModel: "聊天模型"
            }
        }
        var wireKey: String {
            switch self {
            case .memory: "text"
            case .piModel: "pi_model"
            default: rawValue
            }
        }
    }
    struct Editor: Identifiable {
        let id = UUID(), owner: String, botID: String, field: Field
        var revision: String
    }
    struct Draft { var text: String, original: String, revision: String }
    @Published private(set) var owner = ""
    @Published private(set) var botID = ""
    @Published private(set) var token = UUID()
    @Published var appearancePresented = false
    @Published var shape = "none"
    @Published private(set) var originalShape = "none"
    @Published private(set) var originalColor = "clay"
    @Published private(set) var appearanceRevision = ""
    @Published var appearanceSaving = false
    @Published var appearanceError: String?
    @Published private(set) var paletteResetShape = "none"
    @Published var editor: Editor?
    @Published var editorSaving = false
    @Published var editorError: String?
    @Published private(set) var drafts: [String: Draft] = [:]
    private var appearances: [String: String] = [:]
    func key(_ owner: String, _ id: String, _ field: Field) -> String { owner + "|" + id + "|" + field.rawValue }
    func owns(_ owner: String, _ bot: String) -> Bool { self.owner == owner && botID == bot }
    func bind(owner: String, bot: BotCoworker) {
        guard !owns(owner, bot.id) else { if !appearanceSaving, appearanceRevision != bot.revision { rebaseAppearance(bot) }; return }
        appearancePresented = false; editor = nil; editorError = nil
        self.owner = owner; botID = bot.id; token = UUID(); appearanceError = nil; appearanceSaving = false
        originalShape = bot.avatarShape; originalColor = bot.avatarColor; appearanceRevision = bot.revision
        shape = appearances[owner + "|" + bot.id] ?? bot.avatarShape
    }
    func close(owner: String, bot: String) {
        guard owns(owner, bot) else { return }
        appearancePresented = false; editor = nil; appearanceSaving = false; token = UUID(); self.owner = ""; botID = ""
    }
    func discard(owner: String, bot: String) {
        let prefix = owner + "|" + bot + "|"
        drafts = drafts.filter { !$0.key.hasPrefix(prefix) }; appearances.removeValue(forKey: owner + "|" + bot)
        close(owner: owner, bot: bot)
    }
    var appearanceDirty: Bool { shape != originalShape }
    func beginPalette() { paletteResetShape = shape }
    func rememberAppearance() { appearances[owner + "|" + botID] = shape }
    func confirmAppearance(_ bot: BotCoworker, submittedShape: String) {
        originalShape = bot.avatarShape; originalColor = bot.avatarColor; appearanceRevision = bot.revision
        if shape == submittedShape { appearances.removeValue(forKey: owner + "|" + botID) }
    }
    func rebaseAppearance(_ bot: BotCoworker) { appearanceRevision = bot.revision; originalShape = bot.avatarShape; originalColor = bot.avatarColor }
    func open(_ field: Field, owner: String, bot: BotCoworker, text: String, revision: String) {
        let key = key(owner, bot.id, field)
        if drafts[key] == nil || drafts[key]?.text == drafts[key]?.original { drafts[key] = .init(text: text, original: text, revision: revision) }
        editorError = nil; editorSaving = false; editor = Editor(owner: owner, botID: bot.id, field: field, revision: drafts[key]?.revision ?? revision)
    }
    var editorText: String {
        get { guard let editor else { return "" }; return drafts[key(editor.owner, editor.botID, editor.field)]?.text ?? "" }
        set { guard let editor else { return }; let key = key(editor.owner, editor.botID, editor.field); guard var draft = drafts[key] else { return }; draft.text = newValue; drafts[key] = draft }
    }
    var editorDirty: Bool { guard let editor, let draft = drafts[key(editor.owner, editor.botID, editor.field)] else { return false }; return draft.text != draft.original }
    func confirmEditor(_ transaction: Editor, text: String, revision: String) {
        let key = key(transaction.owner, transaction.botID, transaction.field)
        if drafts[key]?.text == text { drafts[key] = .init(text: text, original: text, revision: revision) }
        if editor?.id == transaction.id { editor = nil; editorError = nil }
    }
}
