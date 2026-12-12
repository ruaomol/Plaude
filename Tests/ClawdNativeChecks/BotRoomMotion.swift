import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct BotRoomMotionChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let suite = "bot-room-motion-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        let view = NSHostingView(rootView: SidebarWebSurface(role: "botRoom").environmentObject(store))
        let window = NSWindow(contentRect: .init(x: 30, y: 40, width: 780, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
        func wait(_ name: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<180 {
                if (try? await condition()) == true { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw RPCError("Timeout: " + name)
        }
        var renderer: WKWebView?
        try await wait("shipped room renderer is ready") {
            for web in descendants(view).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("typeof window.plaudeSidebarUpdate==='function' && !!document.querySelector('[data-bot-thread]')")) as? Bool == true {
                    renderer = web
                    return true
                }
            }
            return false
        }
        guard let web = renderer else { throw RPCError("Room view missing") }
        var bots = [["id": "clx-a", "name": "墨白", "avatarShape": "fedora"], ["id": "clx-a-peer", "name": "青岚", "avatarShape": "cat"]]
        let user: [String: Any] = ["id": "user-1", "human": true, "text": "请 @clx-a-peer 发言"]
        let first: [String: Any] = ["id": "first", "botID": "clx-a", "taskID": "task-a", "text": "青岚会接着说。@clx-a-peer 请说。"]
        let second: [String: Any] = ["id": "second", "botID": "clx-a-peer", "taskID": "task-b", "text": "已经收到，正文立刻显示。"]
        var visit = "room-visit-1", room = "fixture-room-a", reduced = false
        func publish(_ items: [[String: Any]], state: String = "", member: String = "", loading: Bool = false, viewport: [String: Any] = [:]) async throws {
            let snapshot: [String: Any] = ["profile": "fixture", "roomID": room, "name": "群聊", "roomRevision": "r1",
                "renderToken": visit, "coworkers": bots, "items": items, "working": !state.isEmpty, "workState": state,
                "workMemberID": member, "workTaskID": member.isEmpty ? "" : "task-b", "reducedMotion": reduced, "loading": loading, "viewport": viewport]
            _ = try await web.callAsyncJavaScript("window.plaudeSidebarUpdate(snapshot);return true", arguments: ["snapshot": snapshot], in: nil, contentWorld: .page)
        }
        func body(_ condition: String) async throws -> Bool {
            try await web.evaluateJavaScript(condition) as? Bool == true
        }
        try await publish([], loading: true)
        try await wait("cold room shows neither fake empty state nor restored history") {
            try await body("document.querySelector('[data-bot-thread=fixture-room-a]') && !document.querySelector('.bot-thread-empty,[data-message-id]')")
        }
        try await publish([user, first])
        try await wait("history renders at rest with one deliberate mention") {
            try await body("document.querySelector('[data-message-id=first]')?.querySelectorAll('.bot-mention').length===1 && document.querySelector('.bot-human-message')?.textContent.includes('@青岚') && !document.querySelector('[data-room-work-state]')")
        }
        _ = try await web.evaluateJavaScript("window.savedReply=document.querySelector('[data-message-id=first]');true")
        try await publish([user, first], state: "queued", member: "clx-a-peer")
        try await wait("queued status and real member") {
            try await body("document.querySelector('[data-room-work-state=queued]')?.textContent.includes('青岚') && !!document.querySelector('.bot-live-actor [data-bot-id=clx-a-peer] svg') && window.savedReply===document.querySelector('[data-message-id=first]')")
        }
        _ = try await web.evaluateJavaScript("window.savedStatus=document.querySelector('[data-room-work-state]');window.savedActor=document.querySelector('.bot-live-actor svg');true")
        for state in ["running", "approval", "stopping"] {
            try await publish([user, first], state: state, member: "clx-a-peer")
            try await wait("native phase " + state) {
                try await body("window.savedStatus===document.querySelector('[data-room-work-state=\(state)]') && window.savedActor===document.querySelector('.bot-live-actor svg')")
            }
        }
        try await publish([user, first, second])
        try await wait("immediate prose and same actor at the response anchor") {
            try await body("(()=>{const a=document.querySelector('.bot-live-actor'),b=document.querySelector('[data-bot-lane=\"reply:second\"] .bot-actor-slot');return !!b && !document.querySelector('[data-room-work-state]') && document.querySelector('[data-message-id=second]')?.textContent.includes('正文立刻显示') && window.savedActor===a.querySelector('svg') && Math.abs(a.getBoundingClientRect().top-b.getBoundingClientRect().top)<1})()")
        }
        reduced = true
        room = "fixture-room-b"
        visit = "room-visit-2"
        try await publish([user])
        try await wait("new room has no stale message, status, or jump control") {
            try await body("document.documentElement.dataset.reducedMotion==='true' && document.querySelector('[data-bot-thread=fixture-room-b]')?.contains(document.querySelector('[data-message-id=user-1]')) && !document.querySelector('[data-message-id=first], [data-room-work-state], .bot-thread-latest')")
        }
        try await publish([user], state: "running")
        try await wait("unattributed room work has no invented speaker") {
            try await body("document.querySelector('[data-room-work-state=running]') && !document.querySelector('[data-room-work-state] strong,.bot-live-actor [data-bot-id]')")
        }
        let history: [[String: Any]] = (0..<20).map { i in
            ["id": "history-\(i)", "botID": "clx-a", "taskID": "history-task-\(i)", "text": "Earlier reply \(i)\n\nRead this without the new reply pulling the scroll position."]
        }
        try await publish([user] + history)
        try await wait("history overflows the viewport") {
            try await body("(()=>{const s=document.querySelector('.bot-thread');return s.scrollHeight>s.clientHeight+400})()")
        }
        _ = try await web.evaluateJavaScript("(()=>{const s=document.querySelector('.bot-thread');s.dispatchEvent(new WheelEvent('wheel',{bubbles:true,deltaY:-120}));s.scrollTop=160;return true})()")
        try await wait("scrolling up releases bottom follow") {
            try await body("!!document.querySelector('.bot-thread-latest') && document.querySelector('.bot-thread').scrollTop===160")
        }
        try await publish([user] + history + [second])
        try await wait("new reply preserves the reading position") {
            try await body("!!document.querySelector('[data-message-id=second]') && document.querySelector('.bot-thread').scrollTop===160")
        }
        room = "fixture-room-a"
        visit = "room-visit-3"
        let previousViewport: [String: Any] = ["pinned": false, "top": 160]
        try await publish([], loading: true, viewport: previousViewport)
        try await publish([user] + history, viewport: previousViewport)
        try await wait("restore reading position after history is ready") {
            try await body("document.querySelector('[data-bot-thread=fixture-room-a]').scrollTop===160")
        }
        room = "fixture-empty"
        visit = "room-visit-4"
        bots += ["wizard", "top", "headphones", "crown"].map { ["id": $0, "name": $0, "avatarShape": $0] }
        try await publish([])
        try await wait("all six original members in one tight portrait") {
            try await body(#"(()=>{const svg=document.querySelector('.bot-thread-empty svg[data-member-count="6"]');if(!svg||svg.hasAttribute('visibility'))return false;const members=Array.from(svg.children);return members.length===6&&members.every(n=>{const box=n.getBoundingClientRect();return n.dataset.memberId&&box.width>10&&box.height>8})})()"#)
        }
        print("PASS: shipped room renderer preserves phases, immediate replies, reading position, and the original six-member portrait")
    }
}
