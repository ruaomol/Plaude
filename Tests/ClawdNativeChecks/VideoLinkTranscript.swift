import AppKit
import PiKit
import WebKit
@testable import Plaude

@main struct VideoLinkTranscriptChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await run()
                app.terminate(nil)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("video-link-transcript-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = folder.lastPathComponent, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"))
        defer { store.shutdown() }
        let preferences = InterfacePreferences(defaults: defaults)
        let quotedURL = "https://www.bilibili.com/video/BV1abcDEF123/?t=1"
        let sharedURL = "https://www.bilibili.com/video/BV1abcDEF123/?t=12&ref=original"
        let quotedThenShared = "> \(quotedURL)\n\n请看看 \(sharedURL)"
        guard let quotedLink = VideoLink.inText(quotedURL).first, let sharedLink = VideoLink.inText(sharedURL).first,
              quotedLink.id == sharedLink.id,
              !TranscriptVideoCards.contains(quotedLink, in: quotedThenShared),
              TranscriptVideoCards.contains(sharedLink, in: quotedThenShared) else {
            throw RPCError("A quoted duplicate cannot own the authored card URL")
        }
        let url = "https://media.example/fixture.mp4?t=12&ref=original"
        let plain = TranscriptItem(id: "video-only", kind: .user, text: url)
        let mixed = TranscriptItem(id: "video-with-text", kind: .user,
                                   text: "保留这段文字。\n\(url)\n\(url)\nhttps://example.com/guide")
        let markdown = TranscriptItem(id: "video-markdown", kind: .user,
                                      text: "请播放 [保留视频标题](<\(url)>)，然后总结。")
        let literals = TranscriptItem(id: "video-literals", kind: .user,
                                      text: "> 引用 \(url)\n\n内联 \u{60}\(url)\u{60}\n\n\u{60}\u{60}\u{60}text\n\(url)\n\u{60}\u{60}\u{60}")
        let ordinary = TranscriptItem(id: "ordinary", kind: .user, text: "https://example.com/guide")
        store.page = .conversation
        store.workspace = folder.path
        store.isConnected = true

        for mode: WorkspaceMode in [.chat, .code, .bot] {
            store.mode = mode
            store.sessionID = "video-" + mode.rawValue
            store.transcript.items = [plain, mixed, markdown, literals, ordinary]
            let coordinator = ChatTranscriptSurface.Coordinator(store: store, botSurface: mode == .bot)
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.setURLSchemeHandler(coordinator, forURLScheme: "plaude-chat")
            configuration.userContentController.add(coordinator, name: "chat")
            let rect = CGRect(x: 0, y: 0, width: 390, height: 760)
            let web = WKWebView(frame: rect, configuration: configuration)
            let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = web
            window.orderFront(nil)
            coordinator.surfaceView = web
            defer { window.orderOut(nil); coordinator.invalidate() }
            func update() {
                coordinator.update(store: store, preferences: preferences, dark: mode == .bot, reducedMotion: true,
                                   transcriptMode: "normal", bottomInset: 0, dockTopInset: 0)
            }
            update()
            web.load(URLRequest(url: coordinator.surfaceURL))
            try await wait("rendered and deduplicated \(mode.rawValue) cards", in: web, """
            (()=>{const rows=[...document.querySelectorAll('[data-message-id]')];
              const find=id=>rows.find(node=>node.dataset.messageId===id);
              const single=find('video-only'),mixed=find('video-with-text'),label=find('video-markdown'),
                    literals=find('video-literals'),ordinary=find('ordinary');
              const card=single?.querySelector('.video-link-card');
              return !!card&&card.textContent.includes('fixture.mp4')&&card.textContent.includes('media.example')
                &&card.type==='button'&&card.title==='\(url)'&&card.getBoundingClientRect().width>180
                &&!single.textContent.includes('https://')&&mixed?.querySelectorAll('.video-link-card').length===1
                &&mixed.textContent.includes('保留这段文字')&&mixed.textContent.includes('https://example.com/guide')
                &&!mixed.textContent.includes('\(url)')&&label?.querySelectorAll('.video-link-card').length===1
                &&label.textContent.includes('请播放 保留视频标题，然后总结。')&&!label.textContent.includes('\(url)')
                &&literals?.querySelectorAll('.video-link-card').length===0
                &&literals.textContent.split('\(url)').length===4
                &&ordinary?.querySelectorAll('.video-link-card').length===0&&!document.querySelector('iframe')
                &&document.documentElement.scrollWidth<=innerWidth+1;})()
            """)
            store.editMessage(plain)
            update()
            try await wait("original URL in \(mode.rawValue) inline editor", in: web, """
            (()=>{const row=document.querySelector('[data-message-id=video-only]');
              return row?.querySelector('textarea')?.value==='\(url)'&&!row.querySelector('.video-link-card');})()
            """)
            store.cancelMessageEdit(userID: plain.id)
            update()
            try await wait("card restored after editing \(mode.rawValue)", in: web,
                           "!!document.querySelector('[data-message-id=video-only] .video-link-card')")
            store.sessionID = "different-" + mode.rawValue
            store.transcript.items = [ordinary]
            update()
            try await wait("previous card hidden on \(mode.rawValue) session switch", in: web, """
            (()=>{const active=document.querySelector('[data-session="different-\(mode.rawValue)"],[data-bot-thread="different-\(mode.rawValue)"]');
              return !!active?.querySelector('[data-message-id=ordinary]')&&!active.querySelector('.video-link-card')
                &&[...document.querySelectorAll('.video-link-card')].every(card=>card.getBoundingClientRect().width===0);})()
            """)
        }
        let roomID = "clx-00000000000000000000000000000001"
        let roomCatalog = try JSONDecoder().decode(JSON.self, from: Data("""
        {"rooms":[{"id":"\(roomID)","name":"Video link test","memberIDs":[],"revision":"1"}],
        "roomLogs":{"\(roomID)":{"events":[
            {"event_id":"human-video","kind":"message.user","payload":{"text":"请看看 \(url)"}},
            {"event_id":"member-link","kind":"message.member","payload":{"text":"\(url)"}}
        ]}}}
        """.utf8))
        store.mode = .bot
        store.botTransport = { _ in roomCatalog }
        await store.refreshBotTeam()
        store.openBotRoom(roomID)
        let room = SidebarWebSurface.Coordinator(store: store, role: "botRoom")
        let roomWeb = room.makeWebView()
        room.sidebar = roomWeb
        let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 390, height: 760),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = roomWeb
        window.orderFront(nil)
        defer { window.orderOut(nil); room.invalidate() }
        room.update(store: store, dark: false, reduced: true, filter: "")
        try await wait("hosted room renders only authored cards", in: roomWeb, """
        document.querySelectorAll('.video-link-card').length===1&&
        document.querySelector('[data-message-id=human-video] .video-link-card')?.title==='\(url)'&&
        document.querySelector('[data-message-id=human-video]')?.textContent.includes('请看看')&&
        !document.querySelector('[data-message-id=human-video]')?.textContent.includes('\(url)')&&
        document.querySelector('[data-message-id=member-link]')?.textContent.includes('fixture.mp4')
        """)
        print("PASS: production Chat/Code/Bot/room WebKit video cards, exact hover URLs, mixed prose, literal code, editing and session ownership")
    }

    @MainActor static func wait(_ label: String, in web: WKWebView, _ script: String) async throws {
        for _ in 0..<240 {
            if (try? await web.evaluateJavaScript(script)) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw RPCError("Timeout: " + label)
    }
}
