import AppKit
import SwiftUI
import PiKit
@testable import PiriAssistant
@testable import Plaude

@main struct DotConversationIsolationChecks {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let fm = FileManager.default
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              home.contains("/plaude-probe-"),
              fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              !fm.fileExists(atPath: PiRuntime.sessions.path) else { throw RPCError("Isolated home required") }
        func check(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
            if !condition() { throw RPCError(reason) }
        }
        func wait(_ reason: String, _ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw RPCError(reason)
        }
        try PiRuntime.prepareDirectories()
        let workspace = URL(fileURLWithPath: fm.currentDirectoryPath)
        let extensions = PiRuntime.home.appendingPathComponent("agent/extensions")
        try fm.createDirectory(at: extensions, withIntermediateDirectories: true)
        try fm.copyItem(at: workspace.appendingPathComponent("Tests/RuntimeBridge/fixtures/pi-offline-provider.ts"),
                        to: extensions.appendingPathComponent("offline.ts"))
        try #"{"defaultProvider":"fixture","defaultModel":"test"}"#.write(to: PiRuntime.home.appendingPathComponent("agent/settings.json"), atomically: true, encoding: .utf8)
        let suite = "plaude-probe-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = PiRuntime.root.appendingPathComponent("dot-conversation-test.json")
        defaults.set(true, forKey: "independentRuntimeV1")
        defaults.set("zh-Hans", forKey: "interfaceLocale")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite) }
        try await store.client.start(executable: PiRuntime.executable)
        store.isConnected = true
        let assistant = PlaudeAssistant(profile: store.profile, window: nil, openMain: {})
        store.bindCuet(assistant, openMain: {})
        store.newConversation(.duet)
        let work = DotChannel(name: "旅行规划", glyph: "plane", color: .rose)
        store.saveDotChannel(work, owner: store.profile)

        store.draft = "First conversation, Osaka itinerary"
        await store.send()
        guard let first = store.sessionID else { throw RPCError("First Pi session was not created: " + (store.error ?? "")) }
        try check(store.transcript.items.contains(where: { $0.text.contains("Osaka itinerary") }), "First reply journal missing")
        store.draft = "Pending follow-up for first session"
        store.requestNewConversation()
        try check(store.sessionID == nil && store.dotChannel == work && store.transcript.items.isEmpty && store.draft.isEmpty,
                  "New chat should be blank while retaining channel membership")
        store.draft = "Second conversation, Kyoto transport"
        await store.send()
        guard let second = store.sessionID else { throw RPCError("Second Pi session was not created: " + (store.error ?? "")) }
        try check(first != second && Set(store.dotConversations(channelID: work.id).map(\.id)) == [first, second],
                  "Same channel lost or reused one session")
        try check(!store.transcript.items.contains(where: { $0.text.contains("Osaka itinerary") }), "Second session inherited the first")
        store.openDotChannel(work)
        try check(store.sessionID == nil && store.transcript.items.isEmpty, "Channel opens a conversation instead of its landing")
        store.openDotConversation(first)
        try await wait("Could not reopen original Pi session") { store.sessionID == first && !store.isLoading }
        try check(store.draft == "Pending follow-up for first session", "First session lost its own draft")
        try check(!store.transcript.items.contains(where: { $0.text.contains("Kyoto transport") }), "First session loaded second transcript")

        let other = DotChannel(name: "工作", glyph: "briefcase", color: .blue)
        store.saveDotChannel(other, owner: store.profile)
        try check(store.dotConversations(channelID: other.id).isEmpty && store.dotConversations().count == 2, "Channel filtering is incorrect")
        store.openDotChannel(.main)
        try check(store.dotChannel.id == DotChannel.main.id && store.sessionID == nil, "All is not a conversation")
        store.openDotConversation(second)
        try await wait("Global history could not find second session") { store.sessionID == second && !store.isLoading }
        try check(store.dotChannel == work && store.transcript.items.contains(where: { $0.text.contains("Kyoto transport") }), "Reopen used wrong channel or transcript")

        let archived = PiriFloatingReply(id: UUID(), question: "Keep this Cuet record", answer: "Channel archive",
            cards: [], activities: [], attachment: nil, showsMusicControls: false, isComplete: true)
        try check(assistant.record(archived, origin: CuetOrigin(channel: work.id, profile: store.profile)),
                  "Could not create isolated Cuet archive fixture")
        try check(store.conversationCallProjection(mode: .duet, session: second, items: store.transcript.items).records.isEmpty,
                  "Channel Cuet archive leaked into the selected Pi conversation")
        store.openDotChannel(work)
        try check(store.conversationCallProjection(mode: .duet, session: "pending", items: []).records.isEmpty,
                  "Channel landing still dumped the Cuet archive")
        try check(assistant.conversationRecords(channel: work.id, native: []).count == 1,
                  "Moving history removed the original archive")
        store.openDotConversation(second)
        try await wait("Could not reopen second session for sidebar") { store.sessionID == second && !store.isLoading }
        let output = workspace.appendingPathComponent("Artifacts/duet-conversations/sidebar.png")
        try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sidebar = DotSidebar().frame(width: 287, height: 620).environmentObject(store).background(Theme.surface)
        let panel = NSPanel(contentRect: NSRect(x: -10000, y: -10000, width: 287, height: 620),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: sidebar)
        panel.contentView = host
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output)
        }

        try check(store.sessionRecords[first] != nil, "First session metadata disappeared")
        let restored = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        try check(Set(restored.dotConversations(channelID: work.id).map(\.id)) == [first, second], "Saved membership did not survive restart")
        restored.shutdown()
        let deleted = await store.performSessionLibraryAction("delete", ids: [second])
        try check(deleted == [second] && store.dotConversations(channelID: work.id).map(\.id) == [first],
                  "Deletion affected an unrelated conversation")
        try check(store.dotChannel == work && store.sessionID == nil && assistant.hasMessages(work.id),
                  "Deleting a Pi conversation damaged channel state or Cuet records")
        func record(_ question: String, channel: DotChannel) throws {
            let reply = PiriFloatingReply(id: UUID(), question: question, answer: "Test answer",
                cards: [], activities: [], attachment: nil, showsMusicControls: false, isComplete: true)
            var origin = CuetOrigin(channel: channel.id, profile: store.profile)
            origin.conversationID = UUID()
            try check(assistant.record(reply, origin: origin), "Could not record test call")
        }
        try record("你能继续帮我整理行程吗？", channel: work)
        try record("其他频道要保留", channel: other)
        let original = assistant.conversationRecords(channel: work.id, native: [])
        let callID = original[0]["id"] as! String
        try check(store.showDotCallHistory(channelID: work.id, focusID: callID), "Could not open call history")
        let callView = DotCallHistoryView(history: .init(channelID: work.id, focusID: callID))
            .frame(width: 710, height: 440).environmentObject(store)
        let historyHost = NSHostingView(rootView: callView)
        panel.setContentSize(.init(width: 710, height: 440))
        panel.contentView = historyHost
        try await Task.sleep(for: .milliseconds(140))
        historyHost.layoutSubtreeIfNeeded()
        if let bitmap = historyHost.bitmapImageRepForCachingDisplay(in: historyHost.bounds) {
            historyHost.cacheDisplay(in: historyHost.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output.deletingLastPathComponent().appendingPathComponent("call-history.png"))
        }
        store.requestCuetDeletion(channel: other.id)
        try check(store.confirmation == nil, "Deletion targeted a different channel")
        store.requestCuetDeletion(channel: work.id, record: callID)
        guard let firstDelete = store.confirmation else { throw RPCError("Missing single deletion confirmation") }
        let removed = await store.confirmAction(id: firstDelete.id.uuidString, value: "")
        try check(removed && assistant.conversationRecords(channel: work.id, native: []).count == 1
            && assistant.hasMessages(other.id), "Single deletion affected unrelated records")
        store.requestCuetDeletion(channel: work.id)
        guard store.confirmation != nil else { throw RPCError("Missing bulk deletion confirmation in channel with Pi conversation") }
        store.cancelConfirmation()
        try check(assistant.hasMessages(work.id), "Cancelled confirmation cleared archive")
        store.requestCuetDeletion(channel: work.id)
        guard let bulk = store.confirmation else { throw RPCError("Missing bulk confirmation") }
        let cleared = await store.confirmAction(id: bulk.id.uuidString, value: "")
        try check(cleared && !assistant.hasMessages(work.id) && assistant.hasMessages(other.id)
            && store.dotConversations(channelID: work.id).map(\.id) == [first], "Bulk delete removed a sibling channel or Pi conversation")
        print("PASS: two Pi journals in one channel, independent drafts, separate Cuet call history, single and bulk delete isolation")
    }
}
