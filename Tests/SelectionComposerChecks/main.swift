import AppKit
import PiKit
@testable import Plaude

@main struct SelectionComposerChecks {
    @MainActor static func main() async {
        let suite="local.plaude.selection-composer."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".json")
        defer {defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index)}
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index)
        store.isConnected=true;store.sessionID="quote-code";store.mode = .code
        store.transcript.user("Synthetic code conversation")
        store.draft="解释这段代码"
        precondition(store.addComposerQuote("    return cached",source:"助手回复"))
        precondition(store.draft=="解释这段代码" && store.composerQuotes.count==1)
        store.isRunning=true;store.queueCodePrompt();store.isRunning=false
        precondition(store.draft.isEmpty && store.composerQuotes.isEmpty)
        let queued=store.queuedPrompts.first!
        precondition(queued.text=="解释这段代码" && queued.quotes.first?.text=="    return cached")
        store.editQueuedPrompt(queued)
        precondition(store.queuedPrompts.isEmpty && store.draft==queued.text && store.composerQuotes==queued.quotes)
        store.newConversation(.chat)
        precondition(store.composerQuotes.isEmpty)
        store.sessionID="quote-other";store.transcript.user("Another synthetic conversation")
        store.draft="另一条草稿";precondition(store.addComposerQuote("another selection",source:"你的消息"))
        store.newConversation()
        await store.openSession(.init(id:"quote-code",title:"Synthetic code conversation",cwd:PiRuntime.workspace.path,updatedAt:""))
        precondition(store.mode == .code && store.draft==queued.text && store.composerQuotes==queued.quotes)
        store.removeComposerQuote(queued.quotes[0].id)
        precondition(store.composerQuotes.isEmpty && store.draft==queued.text)
        await store.openSession(.init(id:"quote-other",title:"Another synthetic conversation",cwd:PiRuntime.workspace.path,updatedAt:""))
        precondition(store.draft=="另一条草稿" && store.composerQuotes.first?.text=="another selection")
        print("Native composer preserves drafts, queued quotes and conversation scope")
    }
}
