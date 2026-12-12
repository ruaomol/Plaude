import PiKit
import Foundation

enum InterfaceLanguage {
    static let supported = Set(["zh-CN", "en-US", "ja-JP"])
    static func normalized(_ value:String)->String {
        switch value.replacingOccurrences(of:"_",with:"-").lowercased().split(separator:"-").first {
        case "en": return "en-US"
        case "ja": return "ja-JP"
        default: return "zh-CN"
        }
    }
    static var current: String {
        normalized(UserDefaults.standard.string(forKey:"interfaceLocale") ?? "zh-CN")
    }
    private static let messages: [String:[String:String]] = {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("InterfaceTranslations.json")
        let source = PlaudeEdition.resourceRoot.appendingPathComponent("Resources/InterfaceTranslations.json")
        let file = bundled.flatMap { FileManager.default.fileExists(atPath:$0.path) ? $0 : nil } ?? source
        guard let data = try? Data(contentsOf:file) else { return [:] }
        return (try? JSONDecoder().decode([String:[String:String]].self,from:data)) ?? [:]
    }()
    static func text(_ key:String,locale:String?=nil)->String { messages[normalized(locale ?? current)]?[key] ?? key }
    static func format(_ key:String,locale:String?=nil,_ arguments:CVarArg...)->String {
        String(format:text(key,locale:locale),locale:Locale(identifier:normalized(locale ?? current)),arguments:arguments)
    }
}
