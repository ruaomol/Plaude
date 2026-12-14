import Foundation
import NaturalLanguage
import AppKit
enum PiriDesktopRoute {
    static let contextLine = "requestedSurface=desktop_app"
    static let musicDestinationLine = "musicDestination=desktop"
    static let playbackReferenceLine = "refersToPlayback=true"

    static func requiresForeground(_ request: String, foregroundBundleID: String? = nil) -> Bool {
        guard !PiriBackgroundDesktopScope.requestsBackground(request),
              !PiriBackgroundDesktopScope.requestsVirtualScreen(request) else { return false }
        if NativeAppControl.windowRequest(request) != nil { return true }

        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let native = #"桌面(?:上的|的|客[户戶]端|端|版|应用)|电脑(?:端|版|客户端)|(?<!手机)(?<!移动)客户端|\b(?:desktop|native|installed)\s+(?:app(?:lication)?|client|version)\b|\b(?:on|in)\s+(?:(?:my|this|the)\s+)?(?:mac(?:book)?|computer|desktop)\b|デスクトップ(?:アプリ|版|クライアント)"#
        let web = #"浏览器|网页版|网页端|网站|\b(?:browser|web\s*(?:page|site)|web\s+(?:app|client|version)|(?:in|using|via)\s+(?:safari|chrome|firefox|ego(?:\s+lite)?))\b|https?://"#
        let action = #"打[开開]|进入|切到|查看|读取|读出|看一下|找|选择|选一|挑|搜索|点击|点开|播放|点[个個]?赞|取消点赞|滚动|输入|填写|操[作控]|\b(?:open|launch|start|activate|switch|use|click|press|tap|drag|fill|like|unlike|play|scroll|type|search|find|select|read|inspect)\b|再生して"#
        let negated = #"(?:(?:不要|别用|不用|而不是|而非|\b(?:not|never|without|rather than|instead of)\b)[^，。；,.!?\n]{0,40})"#
        let clauses = request.components(separatedBy: CharacterSet(charactersIn: "，。！？；,.!?;\n"))
        let asksForNative = clauses.contains {
            $0.range(of: native, options: options) != nil
                && $0.range(of: negated + "(?:" + native + ")", options: options) == nil
        }
        let asksForWeb = clauses.contains {
            $0.range(of: web, options: options) != nil
                && $0.range(of: negated + "(?:" + web + ")", options: options) == nil
        }
        guard !asksForWeb, request.range(of: action, options: options) != nil else { return false }
        if asksForNative || PiriMusicRouting.desktopPlaylistPlayer(in: request) != nil { return true }
        if PiriDesktopScope.requested(in: request) != nil { return true }
        let currentWindow = #"(?:在|对|从|查看|读出)\s*(?:当前|这个|这|前台)(?:的)?(?:应用|程序|窗口|界面)|\b(?:current|frontmost|active)\s+(?:app|window)\b"#
        if foregroundBundleID != nil, request.range(of: currentWindow, options: options) != nil { return true }
        let player = PiriMusicRouting.player(forBundleID: foregroundBundleID)
        if PiriMusicRouting.requestedPlayer(in: request, foreground: player) == .netEase,
           PiriMusicRouting.mentionsDailyRecommendations(request) { return true }
        return request.range(of: #"哔哩哔哩|嗶哩嗶哩|\bbilibili\b|\bb\s*站"#, options: options) != nil
            && request.range(of: #"点赞|點讚|点个赞|點個讚|\b(?:like|unlike)\b"#, options: options) != nil
    }

    static func isForegroundContext(_ context: String) -> Bool {
        context.split(separator: "\n").contains(Substring(contextLine))
    }

    static func requiresSettledAnswer(_ context: String) -> Bool {
        let lines = context.split(separator: "\n")
        return lines.contains(Substring(contextLine))
            || lines.contains(Substring(musicDestinationLine))
            || lines.contains(Substring(playbackReferenceLine))
            || lines.contains(where: { $0.hasPrefix("本对话最近核对的桌面窗口：") })
    }
}

enum PiriReplyLanguage {
    private static let names = ["en": "英语", "ja": "日语", "zh": "中文"]

    static func spokenName(for text: String, locale: String?) -> String? {
        let inferred = detect(in: text)
        let recognized = locale.flatMap { Locale(identifier: $0).language.languageCode?.identifier }
        // Kanji-only Japanese can look Chinese. In that ambiguous case, keep the current recognizer's hint.
        let language = inferred == "zh" && recognized == "ja" ? recognized : inferred ?? recognized
        return language.flatMap { names[$0] }
    }

    static func detect(in text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.simplifiedChinese, .traditionalChinese, .english, .japanese]
        recognizer.processString(text)
        switch recognizer.dominantLanguage {
        case .simplifiedChinese?, .traditionalChinese?: return "zh"
        case .english?:
            // A single Latin app name can outweigh an otherwise Chinese sentence in NaturalLanguage.
            let ideographs = text.unicodeScalars.filter(\.properties.isIdeographic).count
            let latinWords = text.split { !$0.isASCII || !$0.isLetter }.count
            return ideographs >= 2 && ideographs > latinWords ? "zh" : "en"
        case .japanese?: return "ja"
        default: return nil
        }
    }
}


struct PiriBackgroundDesktopScope {
    nonisolated static func requestsVirtualScreen(_ request: String) -> Bool {
        let target = #"虚拟(?:工作)?屏|虚拟显示器|virtual (?:display|screen)"#
        return explicitRequest(request, target: target)
    }

    nonisolated static func requestsBackground(_ request: String) -> Bool {
        explicitRequest(request, target: #"后台|\bbackground\b"#)
            || request.range(of: #"不用切换|不抢焦点"#, options: .regularExpression) != nil
    }

    private nonisolated static func explicitRequest(_ text: String, target: String) -> Bool {
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let negation = #"(?:别|不要|不必|不用|禁止|勿|\b(?:don['’]?t|do not|never|without|not)\b)[^，。；,.!?]{0,20}(?:"# + target + ")"
        return text.range(of: negation, options: options) == nil && text.range(of: target, options: options) != nil
    }
}
