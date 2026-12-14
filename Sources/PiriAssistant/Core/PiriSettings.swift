import Foundation
import Security
import PiKit

package enum PiriBackendKind: String, CaseIterable, Identifiable {
    case pi
    case openAI

    package var id: String { rawValue }
    var title: String {
        switch self {
        case .pi: "PI 运行时"
        case .openAI: "OpenAI 兼容 API"
        }
    }
}

enum PiriWakePhrases {
    static let previousDefaultList = "Hi Piri, Hey Piri, Hi Pirie, Hey Pirie, 嗨 Piri, 嘿 Piri, 嗨皮瑞, 嘿皮瑞, 嗨皮里, 嘿皮里, 海皮瑞"
    static let previousExpandedList = previousDefaultList + ", Hi Prey, Hi Pray, Hi PI, Hi Pie, Hi Pea, Hi Pe, Hi Pery, Hi Perry"
    static let legacyList = previousExpandedList
        + ", Hi Piro, Hey Piro, 嗨 Piro, 嘿 Piro, 嗨皮罗, 嘿皮罗, 海皮罗, 嗨皮洛, 嘿皮洛, Hi Pyro, Hey Pyro"

    static let defaultList = "小 C, 小西, 你好小 C, Cuet, Hey Cuet"

    static func migrating(_ storedValue: String?) -> String {
        guard let storedValue else { return defaultList }
        let trimmed = storedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return [previousDefaultList, previousExpandedList, legacyList, "你好小 C, Hi Plaude, Hey Plaude, Hi Piri"].contains(trimmed) ? defaultList : storedValue
    }
}

/// User preferences. Secrets live in the login Keychain, everything else in UserDefaults.
@MainActor
package final class PiriSettings: ObservableObject {
    package static let shared = PiriSettings()
    nonisolated package static var defaultsSuiteName: String {
        #if DEBUG
        // Isolated probes must not reuse the live defaults or Keychain service.
        if PlaudeEdition.publicBundleIdentifier.hasPrefix("app.plaude.test.") {
            return PlaudeEdition.publicBundleIdentifier + ".assistant"
        }
        #endif
        return (Bundle.main.bundleIdentifier ?? (PlaudeEdition.isPublic ? PlaudeEdition.publicBundleIdentifier : "local.plaude.native")) + ".assistant"
    }
    private let store = UserDefaults(suiteName: PiriSettings.defaultsSuiteName)!

    @Published package var backend: PiriBackendKind { didSet { store.set(backend.rawValue, forKey: Key.backend) } }
    @Published package var complexModel: String { didSet { store.set(complexModel, forKey: "complexModel") } }
    @Published package var complexEffort: String { didSet { store.set(complexEffort, forKey: "complexEffort") } }
    @Published package var fnDictation: Bool { didSet { store.set(fnDictation, forKey: "fnDictation") } }
    @Published package var minimizedSummary: Bool { didSet { store.set(minimizedSummary, forKey: "minimizedSummary") } }
    @Published package var piModel: String { didSet { store.set(piModel, forKey: Key.piModel) } }
    @Published package var apiBaseURL: String { didSet { store.set(apiBaseURL, forKey: Key.apiBaseURL) } }
    @Published package var apiModel: String { didSet { store.set(apiModel, forKey: Key.apiModel) } }
    @Published package var apiSupportsImages: Bool { didSet { store.set(apiSupportsImages, forKey: Key.apiImages) } }
    @Published package private(set) var apiKey: String

    package var directAPIReady: Bool {
        (try? PiEndpointCatalog.validated(format: .chat, address: apiBaseURL, model: apiModel, apiKey: apiKey)) != nil
    }

    /// Validate the complete draft before changing the active connection.
    /// A failed Keychain update must preserve the last working configuration.
    package func saveDirectAPI(address: String, model: String, key: String, images: Bool) throws {
        let endpoint = try PiEndpointCatalog.validated(format: .chat, address: address, model: model, apiKey: key)
        if endpoint.key != apiKey {
            guard PiriKeychain.set(endpoint.key, account: Key.apiKey) else {
                throw RPCError("无法保存至钥匙串，请检查访问权限。")
            }
            apiKey = endpoint.key
        }
        apiBaseURL = endpoint.base
        apiModel = endpoint.name
        apiSupportsImages = images
        backend = .openAI
    }

    @Published package var wakeEnabled: Bool { didSet { store.set(wakeEnabled, forKey: Key.wake) } }
    @Published package var wakePhrases: String { didSet { store.set(wakePhrases, forKey: Key.wakePhrases) } }
    @Published package var speakResponses: Bool { didSet { store.set(speakResponses, forKey: Key.speak) } }
    @Published package var voiceIdentifier: String { didSet { store.set(voiceIdentifier, forKey: Key.voice) } }
    @Published package var speechRate: Double { didSet { store.set(speechRate, forKey: Key.rate) } }
    @Published package var followUpListening: Bool { didSet { store.set(followUpListening, forKey: Key.followUp) } }
    @Published package var playSounds: Bool {
        didSet {
            store.set(playSounds, forKey: Key.sounds)
            if !playSounds {
                PiriOperationFeedback.shared.stopAll()
                PiriEarcon.stop()
            }
        }
    }
    @Published package var cueVolume: Double {
        didSet {
            store.set(cueVolume, forKey: Key.cueVolume)
            if cueVolume <= 0 {
                PiriOperationFeedback.shared.stopAll()
                PiriEarcon.stop()
            }
        }
    }
    @Published package var playWaitingSounds: Bool {
        didSet {
            store.set(playWaitingSounds, forKey: Key.waitingSounds)
            if !playWaitingSounds {
                PiriOperationFeedback.shared.stopAll()
            }
        }
    }
    @Published package var orbResponsiveness: Double { didSet { store.set(orbResponsiveness, forKey: Key.orbResponsiveness) } }
    @Published package var orbGlowEnabled: Bool { didSet { store.set(orbGlowEnabled, forKey: Key.orbGlow) } }
    @Published package var windowHaloEnabled: Bool { didSet { store.set(windowHaloEnabled, forKey: Key.windowHalo) } }

    @Published package var desktopControl: Bool { didSet { store.set(desktopControl, forKey: Key.desktop) } }
    @Published package var leftSelectionEnabled: Bool { didSet { store.set(leftSelectionEnabled, forKey: Key.leftSelection) } }
    @Published package var rightLassoEnabled: Bool { didSet { store.set(rightLassoEnabled, forKey: Key.rightLasso) } }
    @Published package var hotKeyEnabled: Bool { didSet { store.set(hotKeyEnabled, forKey: Key.hotKey) } }

    private enum Key {
        static let backend = "backend", piModel = "piModel", apiBaseURL = "apiBaseURL", apiModel = "apiModel"
        static let apiImages = "apiSupportsImages", apiKey = "api-key", wake = "wakeEnabled"
        static let wakePhrases = "wakePhrases", speak = "speakResponses", voice = "voiceIdentifier"
        static let rate = "speechRate", followUp = "followUpListening", sounds = "playSounds", cueVolume = "cueVolume"
        static let waitingSounds = "playWaitingSounds"
        static let orbResponsiveness = "orbResponsiveness", orbGlow = "orbGlowEnabled", windowHalo = "windowHaloEnabled"
        static let desktop = "desktopControl", hotKey = "hotKeyEnabled"
        static let leftSelection = "leftSelectionEnabled", rightLasso = "rightLassoEnabled"
    }

    private init() {
        let previous = UserDefaults.standard
        if store.object(forKey: Key.wake) == nil {
            store.set(previous.bool(forKey: "companionWakeEnabled"), forKey: Key.wake)
            let phrase = previous.string(forKey: "companionWakePhrase")?.trimmingCharacters(in: .whitespacesAndNewlines)
            store.set(phrase?.isEmpty == false ? phrase : PiriWakePhrases.defaultList, forKey: Key.wakePhrases)
            let selection = previous.object(forKey: "companionSelectionEnabled") as? Bool ?? true
            store.set(selection, forKey: Key.leftSelection)
            store.set(selection, forKey: Key.rightLasso)
        }
        store.register(defaults: [
            Key.backend: PiriBackendKind.pi.rawValue,
            Key.apiBaseURL: "https://api.openai.com/v1",
            Key.apiModel: "gpt-4o-mini",
            Key.apiImages: true,
            Key.wake: false,
            Key.wakePhrases: PiriWakePhrases.defaultList,
            Key.speak: true,
            Key.rate: 0.50,
            Key.followUp: true,
            Key.sounds: true,
            Key.cueVolume: PiriEarcon.defaultVolume,
            Key.waitingSounds: true,
            Key.orbResponsiveness: 1.0,
            Key.orbGlow: true,
            Key.windowHalo: true,
            Key.desktop: true,
            Key.leftSelection: true,
            Key.rightLasso: true,
            Key.hotKey: true
        ])
        backend = PiriBackendKind(rawValue: store.string(forKey: Key.backend) ?? "") ?? .pi
        complexModel = store.string(forKey: "complexModel") ?? ""
        complexEffort = store.string(forKey: "complexEffort") ?? ""
        fnDictation = store.bool(forKey: "fnDictation")
        minimizedSummary = store.bool(forKey: "minimizedSummary")
        piModel = store.string(forKey: Key.piModel) ?? ""
        apiBaseURL = store.string(forKey: Key.apiBaseURL) ?? ""
        apiModel = store.string(forKey: Key.apiModel) ?? ""
        apiSupportsImages = store.bool(forKey: Key.apiImages)
        apiKey = PiriKeychain.get(account: Key.apiKey) ?? ""
        wakeEnabled = store.bool(forKey: Key.wake)
        let storedWakePhrases = store.string(forKey: Key.wakePhrases)
        let migratedWakePhrases = PiriWakePhrases.migrating(storedWakePhrases)
        wakePhrases = migratedWakePhrases
        if let storedWakePhrases, migratedWakePhrases != storedWakePhrases {
            store.set(migratedWakePhrases, forKey: Key.wakePhrases)
        }
        speakResponses = store.bool(forKey: Key.speak)
        voiceIdentifier = store.string(forKey: Key.voice) ?? ""
        speechRate = store.double(forKey: Key.rate)
        followUpListening = store.bool(forKey: Key.followUp)
        playSounds = store.bool(forKey: Key.sounds)
        let storedCueVolume = store.double(forKey: Key.cueVolume)
        cueVolume = storedCueVolume.isFinite ? min(1, max(0, storedCueVolume)) : PiriEarcon.defaultVolume
        playWaitingSounds = store.bool(forKey: Key.waitingSounds)
        let storedResponsiveness = store.double(forKey: Key.orbResponsiveness)
        orbResponsiveness = storedResponsiveness.isFinite ? min(1.5, max(0.6, storedResponsiveness)) : 1.0
        orbGlowEnabled = store.bool(forKey: Key.orbGlow)
        windowHaloEnabled = store.bool(forKey: Key.windowHalo)
        desktopControl = store.bool(forKey: Key.desktop)
        leftSelectionEnabled = store.bool(forKey: Key.leftSelection)
        rightLassoEnabled = store.bool(forKey: Key.rightLasso)
        hotKeyEnabled = store.bool(forKey: Key.hotKey)
        store.removeObject(forKey: "orbStyle")
    }

    package func restoreWakePhrases() { wakePhrases = PiriWakePhrases.defaultList }

    var pinnedPiModel: String? {
        let explicit = piModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return explicit.isEmpty ? nil : explicit
    }

    func resolvedPiModel(complex: Bool, image: Bool, catalog: PiModelCatalog = .load()) -> String? {
        CuetModelRoute.choose(pinned: pinnedPiModel, primary: catalog.chatModel ?? (PlaudeEdition.isPublic ? nil : catalog.callModel),
                              advanced: complexModel, complex: complex, image: image, models: catalog.models)
    }
}

enum PiriKeychain {
    private static let service = PiriSettings.defaultsSuiteName

    static func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, account: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if value.isEmpty {
            let result = SecItemDelete(base as CFDictionary)
            return result == errSecSuccess || result == errSecItemNotFound
        }
        let changes = [kSecValueData as String: Data(value.utf8)]
        let result = SecItemUpdate(base as CFDictionary, changes as CFDictionary)
        guard result == errSecItemNotFound else { return result == errSecSuccess }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
