import AppKit
import PiKit
@testable import Plaude

@main struct LanguageSyncChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.language-sync."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            defaults.set("en-US",forKey:"interfaceLocale")
            let prefs=InterfacePreferences(defaults:defaults),store=AppStore(starting:false,defaults:defaults)
            precondition(store.interfaceLocale == "en-US","Saved app language ignored at startup")
            prefs.desktopClawdDetached=true;prefs.motion="reduced";prefs.clawdSounds=false
            store.isConnected=true;store.sessionID="language-fixture";store.sessionTitle="用户的原始标题"
            store.transcript.user("An untouched user message")
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults)
            controller.showQuickChat();try! await Task.sleep(for:.milliseconds(220))
            let bubble=app.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
            @MainActor func editor(_ root:NSView)->ComposerTextView? {
                if let field=root as? ComposerTextView { return field }
                return root.subviews.lazy.compactMap { editor($0) }.first
            }
            let field=editor(bubble.contentView!)!
            field.insertText("draft 保留",replacementRange:NSRange(location:NSNotFound,length:0))
            let draft=controller.quickDraft
            for (locale,newChat,menuTitle) in [("en-US","New chat","Choose conversation"),("ja-JP","新しいチャット","会話を選択"),("zh-CN","新对话","选择会话")] {
                store.setInterfaceLocale(locale);try! await Task.sleep(for:.milliseconds(180))
                precondition(bubble.model.locale==locale && controller.quickDraft==draft)
                precondition(editor(bubble.contentView!) === field,"Language switch remounted the native input")
                let pool=HomeCopy.catalog(for:locale)
                precondition((pool.chatPrompts+pool.codePrompts).contains { $0.text==controller.quickPlaceholder },"Pet placeholder is outside the main copy pool")
                controller.showConversationMenu();try! await Task.sleep(for:.milliseconds(80))
                precondition(bubble.model.menuTitle==menuTitle,"Conversation picker title ignored selected language")
                precondition(bubble.model.actions.first?.title==newChat,"New chat action was not translated")
                precondition(bubble.model.actions.contains { $0.title=="用户的原始标题" },"User content was translated or replaced")
                let next=locale=="en-US" ? "ja-JP":"en-US"
                store.setInterfaceLocale(next);try! await Task.sleep(for:.milliseconds(180))
                precondition(bubble.model.menuTitle==InterfaceLanguage.text("选择会话",locale:next),"An open picker kept its old language")
                precondition(bubble.model.actions.first?.title==InterfaceLanguage.text("新对话",locale:next))
                bubble.dismissInteraction();try! await Task.sleep(for:.milliseconds(80))
                precondition(controller.quickDraft==draft && bubble.firstResponder === field)
            }
            precondition(InterfaceLanguage.normalized("en_US")=="en-US" && InterfaceLanguage.normalized("ja_JP")=="ja-JP")
            precondition(InterfaceLanguage.text("新对话",locale:"ja_JP")=="新しいチャット")
            precondition(InterfaceLanguage.format("来自 %@",locale:"en-US","Author").contains("Author"))
            store.openSettings("developer");precondition(store.settingsDestination=="system")
            controller.stop();defaults.removePersistentDomain(forName:suite)
            print("PASS: saved locale, three-language pet/main copy pool, native editor and draft preservation, open conversation picker hot switching, user titles untouched and legacy developer destination mapped to System")
            app.terminate(nil)
        };app.run()
    }
}
