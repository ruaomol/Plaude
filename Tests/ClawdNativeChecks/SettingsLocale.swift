import AppKit
import SwiftUI
import Vision
@testable import Plaude

@main struct SettingsLocaleChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.settings-locale."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!,store=AppStore(starting:false,defaults:defaults)
            let preferences=InterfacePreferences(defaults:defaults)
            preferences.desktopClawdEnabled=false;preferences.motion="reduced";store.isConnected=true
            let hosting=NSHostingView(rootView:SettingsView().environmentObject(store).environmentObject(preferences).environment(\.locale,Locale(identifier:"zh-CN")).environment(\.plaudeReduceMotion,true))
            let window=NSWindow(contentRect:CGRect(x:60,y:60,width:1020,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=hosting;window.orderFrontRegardless()
            for locale in ["zh-CN","en-US","ja-JP"] {
                store.setInterfaceLocale(locale)
                hosting.rootView=SettingsView().environmentObject(store).environmentObject(preferences).environment(\.locale,Locale(identifier:locale)).environment(\.plaudeReduceMotion,true)
                for page in ["system","general","usage","clawd"] {
                    store.openSettings(page);try! await Task.sleep(for:.milliseconds(400))
                    hosting.layoutSubtreeIfNeeded();hosting.displayIfNeeded()
                    let bitmap=hosting.bitmapImageRepForCachingDisplay(in:hosting.bounds)!
                    hosting.cacheDisplay(in:hosting.bounds,to:bitmap)
                    let name="Artifacts/clawd-performance/settings-"+locale+"-"+page+".png"
                    try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name))
                    let request=VNRecognizeTextRequest();request.recognitionLevel = .accurate;request.recognitionLanguages=[locale];request.usesLanguageCorrection=false
                    try! VNImageRequestHandler(cgImage:bitmap.cgImage!).perform([request])
                    let text=(request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:" ")
                    let expected=InterfaceLanguage.text(["system":"本地数据","general":"主题","usage":"每日用量","clawd":"显示桌宠"][page]!,locale:locale)
                    precondition(text.localizedCaseInsensitiveContains(InterfaceLanguage.text("搜索",locale:locale)),"Search placeholder ignored \(locale): \(text)")
                    precondition(text.localizedCaseInsensitiveContains(expected),"Missing localized page \(page)/\(locale): \(text)")
                    if locale=="en-US" {
                        let controls:[String]
                        switch page {
                        case "system":controls=["版本","Pi 连接","重新连接","打开文件夹"]
                        case "general":controls=["对话字体","对话文字大小","小号","中等","大号","字体与字号预览"]
                        case "usage":controls=["用量","对话","最近 30 天的输入与输出用量"]
                        default:controls=["位置","大小","声音"]
                        }
                        let compact=text.filter { !$0.isWhitespace }
                        for key in controls {
                            let label=InterfaceLanguage.text(key,locale:locale).filter { !$0.isWhitespace }
                            precondition(compact.localizedCaseInsensitiveContains(label),"Missing localized control \(key): \(text)")
                        }
                    }
                    if page == "system" {
                        precondition(!text.contains("开发者") && !text.contains("Developer") && !text.contains("ACP"), "Removed developer controls remained")
                        func rowLine(_ key: String) -> VNRecognizedTextObservation? {
                            let label = InterfaceLanguage.text(key, locale: locale).filter { !$0.isWhitespace }
                            return request.results?.first {
                                $0.topCandidates(1).first?.string.filter { !$0.isWhitespace }
                                    .localizedCaseInsensitiveContains(label) == true
                            }
                        }
                        guard let storage = rowLine("本地数据"), let notifications = rowLine("后台任务通知") else {
                            preconditionFailure("Missing system row in \(locale): \(text)")
                        }
                        let gap = (storage.boundingBox.midY - notifications.boundingBox.midY) * hosting.bounds.height
                        precondition(gap > 20 && gap < 90, "Notifications must be the next compact row: \(gap) pt in \(locale)")
                    }
                    print("PASS rendered settings \(page)/\(locale)");fflush(stdout)
                }
            }
            window.orderOut(nil);defaults.removePersistentDomain(forName:suite)
            print("PASS: 12 real native settings pages, hot-switched shared catalogs, localized English control labels and no Developer controls")
            app.terminate(nil)
        };app.run()
    }
}
