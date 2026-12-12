import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Isolated presentation/transaction fixture. Does not create/delete real profiles.
@main struct BotDetailsChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }
        app.run()
    }
    @MainActor static func run() async throws {
        let suite = "local.plaude.bot-details." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-clawd-1.0.1/details")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite) }
        var failedSave = true, saves: [String] = [], permissionFail = true, permissionReplies: [String] = []
        var memories = ["detail-a": "偏好简洁界面。", "detail-b": "负责前端与键盘操作。"]
        var revisions = ["detail-a": "memory-1", "detail-b": "memory-1"]
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("unused-details-index.json"), permissionReply: { id, option in
            if permissionFail { throw RPCError("Probe permission retry") }
            permissionReplies.append(id.string + ":" + (option ?? "cancel"))
        })
        defer { store.shutdown() }
        let rows: JSON = .object(["bots": .array([
            .object(["id": .string("detail-a"), "name": .string("Plaude"), "role": .string("团队协调"), "instructions": .string("理解目标，实际分工与核验。"), "avatarShape": .string("blob"), "avatarColor": .string("clay"), "revision": .string("profile-a"), "sessionID": .string("details-session-a"), "workspace": .string("/tmp")]),
            .object(["id": .string("detail-b"), "name": .string("小橙"), "role": .string("设计与前端"), "avatarShape": .string("triangle"), "avatarColor": .string("sage"), "revision": .string("profile-b"), "sessionID": .string("details-session-b"), "workspace": .string("/tmp")])
        ]), "rooms": .array([]), "tasks": .array([]), "activity": .array([])])
        store.botTransport = { fields in
            if fields["action"]?.string == "list" { return rows }
            guard fields["action"]?.string == "memory", let id = fields["bot_id"]?.string else { throw RPCError("Unexpected details fixture action") }
            if let value = fields["text"]?.string {
                saves.append(fields["revision"]!.string)
                if failedSave { throw RPCError("Probe memory retry") }
                precondition(fields["revision"]?.string == revisions[id], "Memory write lost its original revision")
                memories[id] = value; revisions[id] = "memory-2"
            }
            return .object(["memory": .object(["text": .string(memories[id]!), "revision": .string(revisions[id]!)])])
        }
        store.isConnected = true; store.mode = .bot; store.page = .conversation
        await store.refreshBotTeam(); let a = store.botCoworkers[0], b = store.botCoworkers[1]
        store.sessionID = a.sessionID; store.botInspectorVisible = true; await store.loadBotMemory(a)
        precondition(store.botMemoryDraft == memories[a.id] && store.botMemoryOwnerID == a.id)
        store.openBotInspectorField(.memory, bot: a)
        store.botInspectorEditing.editorText = "保留我的未保存记忆。"
        await store.saveBotInspectorField()
        precondition(store.botInspectorEditing.editorText == "保留我的未保存记忆。" && store.botInspectorEditing.editorError != nil)
        store.sessionID = b.sessionID; store.botInspectorVisible = true; await store.loadBotMemory(b)
        precondition(store.botMemoryDraft == memories[b.id] && store.botMemoryOwnerID == b.id)
        store.sessionID = a.sessionID; store.botInspectorVisible = true; await store.loadBotMemory(a)
        store.openBotInspectorField(.memory, bot: a)
        precondition(store.botInspectorEditing.editorText == "保留我的未保存记忆。" && store.botMemoryOwnerID == a.id)
        failedSave = false; await store.saveBotInspectorField()
        precondition(saves == ["memory-1", "memory-1"] && memories[a.id] == store.botMemoryDraft && store.botMemory["revision"].string == "memory-2")
        store.botError = nil
        @MainActor func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        @MainActor func wait(_ check: () async throws -> Bool, line: UInt = #line) async throws {
            for _ in 0..<180 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(30)) }
            throw RPCError("Bot details component did not become ready at line \(line)")
        }
        @MainActor func capture(_ host: NSView, _ name: String) async throws {
            host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(220))
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        let memory = NSHostingView(rootView: BotInspectorView(bot: a).environmentObject(store))
        let window = NSWindow(contentRect: .init(x: 30, y: 60, width: 310, height: 640), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let foreground = NSWorkspace.shared.frontmostApplication
        window.isReleasedWhenClosed = false; window.contentView = memory; window.appearance = NSAppearance(named: .aqua)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) }
        }
        store.botInspectorSection = "activity"
        try await wait { guard let web = all(memory).compactMap({ $0 as? WKWebView }).first else { return false }; return (try await web.evaluateJavaScript("!!window.plaudeBot")) as? Bool == true }
        try await capture(memory, "inspector-activity-light")
        window.appearance = NSAppearance(named: .darkAqua)
        try await capture(memory, "inspector-activity-dark")
        window.appearance = NSAppearance(named: .aqua)
        store.botInspectorSection = "library"
        try await wait { guard let web = all(memory).compactMap({ $0 as? WKWebView }).first else { return false }; return (try await web.evaluateJavaScript("!!window.plaudeBot")) as? Bool == true }
        try await wait { !store.botMemoryLoading }
        precondition(!all(memory).contains { $0 is NSTextView }, "The reading pane opened a permanent memory editor")
        try await capture(memory, "memory-details-read")
        store.openBotInspectorField(.memory, bot: a)
        try await wait { window.attachedSheet?.contentView.map(all)?.contains { ($0 as? NSTextView)?.string == store.botMemoryDraft } == true }
        store.botInspectorEditing.editorText += "\n桌面与会话保持同一工作上下文。"
        try await capture(window.attachedSheet!.contentView!, "memory-details-light")
        window.appearance = NSAppearance(named: .darkAqua); try await capture(window.attachedSheet!.contentView!, "memory-details-dark")
        store.botInspectorEditing.editor = nil
        try await wait { window.attachedSheet == nil }
        store.botEditor = a.id
        let editor = NSHostingView(rootView: BotEditorView().environmentObject(store).environment(\.plaudeWindowSize, CGSize(width: 900, height: 760)))
        window.setContentSize(.init(width: 414, height: 374)); window.contentView = editor; window.appearance = NSAppearance(named: .aqua)
        try await wait {
            for web in all(editor).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("!!window.plaudeBot")) as? Bool == true { return true }
            }
            return false
        }
        try await capture(editor, "coworker-editor-light")
        let initialHero = all(editor).compactMap { $0 as? WKWebView }.first!
        _ = try await initialHero.evaluateJavaScript("window.fixtureHero=window.plaudeBot.svg;true")
        let beforePalette = window.frame
        store.botEditorShowsAppearance = true
        let appearanceHost = editor
        var picker: WKWebView?
        try await wait {
            for web in NSApp.windows.flatMap({ $0.contentView.map(all) ?? [] }).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("!!document.querySelector('.appearance-shape')")) as? Bool == true { picker = web; return true }
            }
            return false
        }
        let gallery = picker!, hero = initialHero
        precondition(window.frame == beforePalette && gallery.window !== window, "Appearance replaced or resized the form")
        try await wait { (try await hero.evaluateJavaScript("!!window.plaudeBot")) as? Bool == true }
        precondition(hero === initialHero, "Appearance navigation replaced the living avatar")
        let choices = try await gallery.evaluateJavaScript("({shapes:document.querySelectorAll('.appearance-shape').length,colors:document.querySelectorAll('.appearance-color').length,overflow:[...document.querySelectorAll('.appearance-shape')].some(b=>b.getBoundingClientRect().bottom>innerHeight+1)})") as! [String: Any]
        precondition(choices["shapes"] as? Int == 14 && choices["colors"] as? Int == 0 && choices["overflow"] as? Bool == false)
        _ = try await gallery.evaluateJavaScript("document.querySelector('[aria-label=蝴蝶结]').click();true")
        try await wait { (try await hero.evaluateJavaScript("window.plaudeBot.options.shape==='bow' && window.fixtureHero===window.plaudeBot.svg")) as? Bool == true }
        try await capture(appearanceHost, "appearance-editor-light")
        let pickerImage = try await gallery.takeSnapshot(configuration: nil)
        try NSBitmapImageRep(data: pickerImage.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("appearance-picker-native.png"))
        let frames = folder.appendingPathComponent("appearance-frames"); try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        for frame in 0..<42 {
            if frame == 0 { _ = try await gallery.evaluateJavaScript("document.querySelector('[aria-label=巫师帽]').click();true") }
            if frame == 14 { _ = try await gallery.evaluateJavaScript("document.querySelector('[aria-label=小花]').click();true") }
            if frame == 28 { _ = try await gallery.evaluateJavaScript("document.querySelector('[aria-label=蝴蝶结]').click();true") }
            try await Task.sleep(for: .milliseconds(50))
            let bitmap = appearanceHost.bitmapImageRepForCachingDisplay(in: appearanceHost.bounds)!
            appearanceHost.cacheDisplay(in: appearanceHost.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: frames.appendingPathComponent(String(format: "%03d.png", frame)))
        }
        try await wait { (try await hero.evaluateJavaScript("window.plaudeBot.options.shape==='bow'")) as? Bool == true }
        _ = try await gallery.evaluateJavaScript("window.webkit.messageHandlers.botAppearance.postMessage({action:'shape',value:'invalid-shape',nonce:window.plaudeAppearanceToken});true")
        try await Task.sleep(for: .milliseconds(60))
        let afterInvalid = try await hero.evaluateJavaScript("window.plaudeBot.options.shape") as? String
        precondition(afterInvalid == "bow")
        store.botWorking = true
        try await wait { !store.botEditorShowsAppearance && gallery.window?.isVisible != true }
        _ = try? await gallery.evaluateJavaScript("window.webkit.messageHandlers.botAppearance.postMessage({action:'shape',value:'hard',nonce:window.plaudeAppearanceToken});true")
        try await Task.sleep(for: .milliseconds(80))
        let afterDisabled = try await hero.evaluateJavaScript("window.plaudeBot.options.shape") as? String
        precondition(afterDisabled == "bow")
        store.botWorking = false; store.botEditorShowsAppearance = true
        var reopened: WKWebView?
        try await wait {
            for web in NSApp.windows.flatMap({ $0.contentView.map(all) ?? [] }).compactMap({ $0 as? WKWebView }) where web.window?.isVisible == true {
                if (try? await web.evaluateJavaScript("!!document.querySelector('.appearance-reset:not(:disabled)')")) as? Bool == true { reopened = web; return true }
            }
            return false
        }
        _ = try await reopened!.evaluateJavaScript("document.querySelector('.appearance-reset').click();true")
        try await wait { (try await hero.evaluateJavaScript("window.plaudeBot.options.shape==='none'")) as? Bool == true }
        store.botEditorShowsAppearance = false
        store.botEditor = "group"
        window.setContentSize(.init(width: 414, height: 530))
        window.contentView = NSHostingView(rootView: BotEditorView().environmentObject(store).environment(\.plaudeWindowSize, CGSize(width: 900, height: 760)))
        try await Task.sleep(for: .milliseconds(300)); try await capture(window.contentView!, "group-editor-light")
        store.botEditor = nil
        // The destructive card keeps its original target when navigation changes.
        store.requestBotCleanup(a, deleting: true)
        let confirmationID = store.confirmation!.id.uuidString
        store.sessionID = b.sessionID
        let confirm = NSHostingView(rootView: SidebarWebSurface(role: "confirmation", filter: "main").environmentObject(store).background(Theme.canvas))
        window.setContentSize(.init(width: 760, height: 620)); window.contentView = confirm
        try await wait { guard let web = all(confirm).compactMap({ $0 as? WKWebView }).first else { return false }; return (try await web.evaluateJavaScript("!!document.querySelector('.bot-confirmation-title svg')")) as? Bool == true }
        let confirmWeb = all(confirm).compactMap { $0 as? WKWebView }.first!
        do { try await wait { (try await confirmWeb.evaluateJavaScript("Number(getComputedStyle(document.querySelector('[role=alertdialog]')).opacity)>.99")) as? Bool == true } }
        catch {
            print(try await confirmWeb.evaluateJavaScript("JSON.stringify({visibility:document.visibilityState,focus:document.hasFocus(),dialog:[...document.querySelectorAll('[role=alertdialog],[role=dialog]')].map(e=>({role:e.role,opacity:getComputedStyle(e).opacity,rect:e.getBoundingClientRect().toJSON(),html:e.outerHTML.slice(0,1200)}))})") as Any)
            throw error
        }
        let context = try await confirmWeb.evaluateJavaScript("({title:document.querySelector('.bot-confirmation-title').textContent,nestedCards:document.querySelectorAll('.bot-confirmation-target,.bot-confirmation-scopes').length,focus:document.activeElement.textContent,overflow:document.documentElement.scrollWidth>innerWidth+1})") as! [String: Any]
        precondition((context["title"] as? String)?.contains(a.name) == true && context["nestedCards"] as? Int == 0 && (context["focus"] as? String)?.contains("取消") == true && context["overflow"] as? Bool == false)
        try await capture(confirm, "coworker-cleanup-confirmation")
        let confirmationImage = try await confirmWeb.takeSnapshot(configuration: nil)
        try NSBitmapImageRep(data: confirmationImage.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("coworker-cleanup-card.png"))
        window.setContentSize(.init(width: 390, height: 420))
        try await wait { (try await confirmWeb.evaluateJavaScript("innerWidth===390 && document.querySelector('[role=alertdialog]').getBoundingClientRect().right<=innerWidth+1 && document.documentElement.scrollWidth<=innerWidth+1")) as? Bool == true }
        try await capture(confirm, "coworker-cleanup-compact")
        store.cancelConfirmation(id: confirmationID)
        let stale = await store.confirmAction(id: confirmationID, value: "")
        precondition(!stale && store.confirmation == nil)
        // Bot's compact disclosure retains the original RPC and option IDs.
        let permission = PermissionRequest(rpcID: .string("bot-original-rpc"), params: .object(["toolCall": .object(["kind": .string("execute"), "rawInput": .object(["command": .string("npm test"), "path": .string("./alarm")])]), "options": .array([
            .object(["optionId": .string("bot-no"), "kind": .string("reject_once"), "name": .string("No")]),
            .object(["optionId": .string("bot-once"), "kind": .string("allow_once"), "name": .string("Once")])])]))
        store.permissions = [permission]
        let permissionHost = NSHostingView(rootView: PermissionCard(request: permission).environmentObject(store).frame(width: 540))
        window.setContentSize(.init(width: 540, height: 240)); window.contentView = permissionHost
        try await wait { guard let web = all(permissionHost).compactMap({ $0 as? WKWebView }).first else { return false }; return (try await web.evaluateJavaScript("!!document.querySelector('.bot-approval-details')")) as? Bool == true }
        let approval = all(permissionHost).compactMap { $0 as? WKWebView }.first!
        try await Task.sleep(for: .milliseconds(450))
        _ = try await approval.evaluateJavaScript("document.querySelector('[data-testid=permission-bot-once]').click();true")
        try await wait { (try await approval.evaluateJavaScript("!!document.querySelector('[role=alert]')")) as? Bool == true }
        precondition(store.permissions.count == 1 && permissionReplies.isEmpty)
        try await capture(permissionHost, "bot-permission-retry")
        permissionFail = false
        _ = try await approval.evaluateJavaScript("document.querySelector('[data-testid=permission-bot-once]').click();true")
        try await wait { store.permissions.isEmpty }
        precondition(permissionReplies == ["bot-original-rpc:bot-once"] && !store.resolve(permission, optionID: "bot-once"))
        let result: [String: Any] = ["passed": true, "scope": "Isolated presentation and protocol fixture, no native profiles mutated", "appearanceChoices":choices,"appearanceSameHero":true,"appearanceReset":true,"appearanceUnknownAndDisabledRejected":true,"memoryDraftOwnership": true, "memoryFailureRetainsDraftAndRevision": true, "memoryBounds": true, "immutableConfirmationTarget": true, "cancelFocus": true, "staleConfirmationRejected": true, "botPermissionRetry": true, "exactPermissionIdentity": true]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("bot-details.json"))
        print("PASS: Bot memory drafts/revisions, native editor, immutable cleanup card, cancel focus, compact permission failure/retry and exact RPC identity")
    }
}
