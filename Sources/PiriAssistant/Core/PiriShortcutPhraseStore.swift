import Foundation

/// Atticus named shortcuts, restricted to re-resolvable native actions in this channel.
/// Persist neither tool arguments nor transient windows, AX handles or coordinates.
@MainActor
final class PiriShortcutPhraseStore {
    struct App: Codable, Equatable {
        let name: String
        let bundle: String
    }

    enum Plan: Equatable {
        case shortcut(String)
        case open([App])
        case request(String)

        var title: String {
            switch self {
            case .request(let text): return text
            case .shortcut(let name): return "运行「\(name)」"
            case .open(let apps): return "打开 " + apps.map(\.name).joined(separator: " → ")
            }
        }

        var valid: Bool {
            switch self {
            case .request(let text):
                return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf16.count <= 8192
            case .shortcut(let name): return PiriShortcutPhraseStore.validShortcut(name)
            case .open(let apps):
                return (1...5).contains(apps.count) && Set(apps.map(\.bundle)).count == apps.count &&
                    apps.allSatisfy { app in
                        PiriShortcutPhraseStore.validShortcut(app.name) && !app.name.contains("/") &&
                        app.bundle.range(of: #"^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+$"#, options: .regularExpression) != nil
                        && app.bundle.utf8.count <= 255
                    }
            }
        }
    }

    enum Mutation: Equatable {
        case bind(phrase: String, plan: Plan)
        case teach(phrase: String, shortcut: String)
        case forget(phrase: String)
    }

    private struct Scope: Codable, Equatable {
        let profile: String?
        let channel: String

        var isValid: Bool {
            (1...512).contains(channel.utf16.count) && !channel.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                && (profile.map { (1...512).contains($0.utf16.count) &&
                    !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) } ?? true)
        }
    }

    private struct Entry: Codable, Equatable {
        let scope: Scope
        let phrase: String
        let shortcut: String?
        let apps: [App]?
        let request: String?

        // The original version-one document stored only shortcut. Reject
        // incomplete or mixed records instead of silently changing their type.
        var plan: Plan? {
            switch (shortcut, apps, request) {
            case (nil, nil, let text?): return .request(text)
            case (let name?, nil, nil): return .shortcut(name)
            case (nil, let apps?, nil): return .open(apps)
            default: return nil
            }
        }

        init(scope: Scope, phrase: String, plan: Plan) {
            self.scope = scope
            self.phrase = phrase
            switch plan {
            case .shortcut(let name): shortcut = name; apps = nil; request = nil
            case .open(let targets): shortcut = nil; apps = targets; request = nil
            case .request(let text): shortcut = nil; apps = nil; request = text
            }
        }
    }

    private struct Document: Codable {
        let version: Int
        let entries: [Entry]
    }

    enum StoreError: LocalizedError {
        case invalidRequest
        case capacity
        case invalidDocument

        var errorDescription: String? {
            switch self {
            case .invalidRequest: return "短语或快捷指令名称无效。"
            case .capacity: return "短语已满，请先移除不用的短语。"
            case .invalidDocument: return "无法安全读取已有短语，未更改。"
            }
        }
    }

    private let file: URL
    private var cachedEntries: [Entry]?
    private static let maxEntries = 160
    private static let maxPerScope = 24

    init(directory: URL) {
        file = directory.appendingPathComponent("shortcut-phrases.json", isDirectory: false)
    }

    /// Registration syntax has explicit delimiters, and consumes the complete request. Unquoted,
    /// multiline and compound requests are not registrations. This does not validate the catalog.
    static func mutation(in request: String) -> Mutation? {
        guard (1...220).contains(request.utf16.count),
              !request.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        var input = request.trimmingCharacters(in: .whitespaces)
        if let last = input.last, ["。", "！", "."].contains(last) {
            input.removeLast()
            input = input.trimmingCharacters(in: .whitespaces)
        }
        if consume("记住短语", from: &input) || consume("Remember phrase", from: &input, ignoringCase: true) {
            guard let phrase = quoted(from: &input),
                  consume("运行快捷指令", from: &input) || consume("to run shortcut", from: &input, ignoringCase: true),
                  let shortcut = quoted(from: &input), input.isEmpty,
                  normalizedPhrase(phrase) != nil, validShortcut(shortcut) else { return nil }
            return .teach(phrase: phrase, shortcut: shortcut)
        }
        if consume("忘记短语", from: &input) || consume("Forget phrase", from: &input, ignoringCase: true) {
            guard let phrase = quoted(from: &input), input.isEmpty, normalizedPhrase(phrase) != nil else { return nil }
            return .forget(phrase: phrase)
        }
        return nil
    }

    func shortcut(for request: String, profile: String?, channel: String) -> String? {
        if case .shortcut(let name) = plan(for: request, profile: profile, channel: channel) { return name }
        return nil
    }

    func plan(for request: String, profile: String?, channel: String) -> Plan? {
        let scope = Scope(profile: profile, channel: channel)
        // Accept only sentence-final ASR punctuation. A longer request goes to Piri.
        var input = request.trimmingCharacters(in: .whitespaces)
        if let last = input.last, "。.!！".contains(last) { input.removeLast() }
        guard scope.isValid, let phrase = Self.normalizedPhrase(input) else { return nil }
        return try? entries().first { $0.scope == scope && $0.phrase == phrase }?.plan
    }

    func list(profile: String?, channel: String) throws -> [(String, Plan)] {
        let scope = Scope(profile: profile, channel: channel)
        return try entries().filter { $0.scope == scope }.compactMap { entry in
            entry.plan.map { (entry.phrase, $0) }
        }
    }

    /// Like Atticus shortcut_name, a proposed trigger must come from this utterance.
    static func grounded(_ phrase: String, in request: String) -> Bool {
        guard let key = normalizedPhrase(phrase) else { return false }
        let input = request.precomposedStringWithCompatibilityMapping.lowercased()
        guard input != key else { return false }
        let pattern = "(?<![a-z0-9_])" + NSRegularExpression.escapedPattern(for: key) + "(?![a-z0-9_])"
        return input.range(of: pattern, options: .regularExpression) != nil
    }

    /// The caller must match the shortcut name to the live Apple Shortcuts catalog before teaching.
    @discardableResult
    func apply(_ mutation: Mutation, profile: String?, channel: String) throws -> Bool {
        let scope = Scope(profile: profile, channel: channel)
        guard scope.isValid else { throw StoreError.invalidRequest }
        var updated = try entries()
        switch mutation {
        case .teach(let phrase, let shortcut):
            return try apply(.bind(phrase: phrase, plan: .shortcut(shortcut)), profile: profile, channel: channel)
        case .bind(let phrase, let plan):
            guard let key = Self.normalizedPhrase(phrase), plan.valid else { throw StoreError.invalidRequest }
            if let index = updated.firstIndex(where: { $0.scope == scope && $0.phrase == key }) {
                guard updated[index].plan != plan else { return false }
                updated[index] = Entry(scope: scope, phrase: key, plan: plan)
            } else {
                guard updated.count < Self.maxEntries,
                      updated.filter({ $0.scope == scope }).count < Self.maxPerScope else { throw StoreError.capacity }
                updated.append(Entry(scope: scope, phrase: key, plan: plan))
            }
        case .forget(let phrase):
            guard let key = Self.normalizedPhrase(phrase) else { throw StoreError.invalidRequest }
            guard let index = updated.firstIndex(where: { $0.scope == scope && $0.phrase == key }) else { return false }
            updated.remove(at: index)
        }
        guard file.isFileURL else { throw StoreError.invalidDocument }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Document(version: 1, entries: updated))
        guard data.count <= 256_000 else { throw StoreError.capacity }
        try data.write(to: file, options: .atomic)
        cachedEntries = updated
        return true
    }

    private func entries() throws -> [Entry] {
        if let cachedEntries { return cachedEntries }
        guard file.isFileURL else { throw StoreError.invalidDocument }
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: file.path) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
            cachedEntries = []
            return []
        }
        catch { throw StoreError.invalidDocument }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= 256_000,
              let content = try? Data(contentsOf: file), content.count <= 256_000,
              let document = try? JSONDecoder().decode(Document.self, from: content),
              document.version == 1, document.entries.count <= Self.maxEntries else { throw StoreError.invalidDocument }
        var checked: [Entry] = []
        for item in document.entries {
            guard item.scope.isValid, Self.normalizedPhrase(item.phrase) == item.phrase,
                  item.plan?.valid == true,
                  checked.filter({ $0.scope == item.scope }).count < Self.maxPerScope,
                  !checked.contains(where: { $0.scope == item.scope && $0.phrase == item.phrase }) else {
                throw StoreError.invalidDocument
            }
            checked.append(item)
        }
        cachedEntries = checked
        return checked
    }

    private static func consume(_ prefix: String, from value: inout String, ignoringCase: Bool = false) -> Bool {
        let options: String.CompareOptions = ignoringCase ? [.anchored, .caseInsensitive] : [.anchored]
        guard let range = value.range(of: prefix, options: options) else { return false }
        value = String(value[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        return true
    }

    private static func quoted(from value: inout String) -> String? {
        guard let open = value.first,
              let close: Character = ["「": "」", "『": "』", "“": "”", "\"": "\""][open],
              let end = value.dropFirst().firstIndex(of: close) else { return nil }
        let result = String(value[value.index(after: value.startIndex)..<end])
        value = String(value[value.index(after: end)...]).trimmingCharacters(in: .whitespaces)
        return result
    }

    static func normalizedPhrase(_ raw: String) -> String? {
        guard raw.utf16.count <= 72,
              !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let key = raw.precomposedStringWithCompatibilityMapping.lowercased().trimmingCharacters(in: .whitespaces)
        guard (2...40).contains(key.utf16.count),
              key.first.map({ $0.isLetter || $0.isNumber }) == true,
              key.last.map({ $0.isLetter || $0.isNumber }) == true,
              key.allSatisfy({ $0.isLetter || $0.isNumber || " -_".contains($0) }) else { return nil }
        return key
    }

    nonisolated private static func validShortcut(_ raw: String) -> Bool {
        (1...96).contains(raw.utf16.count)
            && !raw.hasPrefix("-")
            && !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            && raw == raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func validateFixtures() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = Self(directory: directory)
        let teach = Self.mutation(in: "记住短语「专注」运行快捷指令「专注模式」")
        guard teach == .teach(phrase: "专注", shortcut: "专注模式"),
              Self.mutation(in: "Remember phrase \"Deep work\" to run shortcut \"Focus\"") == .teach(phrase: "Deep work", shortcut: "Focus"),
              Self.mutation(in: "记住短语「专注」运行快捷指令「专注模式」，然后打开邮件") == nil,
              Self.mutation(in: "记住短语专注运行快捷指令专注模式") == nil,
              Self.mutation(in: "记住短语「专注」运行快捷指令「--help」") == nil,
              Self.mutation(in: "记住短语「专注」运行快捷指令「专注模式\"") == nil,
              let teach,
              try store.apply(teach, profile: "one", channel: "work"),
              try !store.apply(teach, profile: "one", channel: "work"),
              store.shortcut(for: "专注", profile: "one", channel: "work") == "专注模式",
              store.shortcut(for: "专注一下", profile: "one", channel: "work") == nil,
              store.shortcut(for: "专注", profile: "two", channel: "work") == nil,
              store.shortcut(for: "专注", profile: "one", channel: "main") == nil,
              Self(directory: directory).shortcut(for: "专注", profile: "one", channel: "work") == "专注模式",
              let forget = Self.mutation(in: "忘记短语「专注」"),
              try store.apply(forget, profile: "one", channel: "work"),
              store.shortcut(for: "专注", profile: "one", channel: "work") == nil else {
            throw NSError(domain: "PiriShortcutPhraseStore", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Exact shortcut phrase parser, persistence or scope failed."])
        }
        let file = directory.appendingPathComponent("shortcut-phrases.json")
        let broken = Data("not a shortcut document".utf8)
        try broken.write(to: file, options: .atomic)
        let corrupted = Self(directory: directory)
        guard corrupted.shortcut(for: "专注", profile: "one", channel: "work") == nil else {
            throw StoreError.invalidDocument
        }
        do {
            _ = try corrupted.apply(teach, profile: "one", channel: "work")
            throw NSError(domain: "PiriShortcutPhraseStore", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Corrupt store was overwritten."])
        } catch StoreError.invalidDocument {
            guard try Data(contentsOf: file) == broken else { throw StoreError.invalidDocument }
        }
    }
}
