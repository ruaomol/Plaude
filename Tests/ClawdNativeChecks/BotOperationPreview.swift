import AppKit
import SwiftUI
import WebKit
import CryptoKit
import PiKit
@testable import Plaude

@main struct BotOperationPreviewChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-screen-20261118")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "local.plaude.bot-operation." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func require(_ value: @autoclosure () -> Bool, _ message: String) throws { if !value() { throw RPCError(message) } }
        let first = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/BotOperationBrowser.png"))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 360, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(calibratedRed: 0.24, green: 0.34, blue: 0.29, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 640, height: 360).fill()
        ("第二帧 · 本地测试画面" as NSString).draw(at: .init(x: 48, y: 170), withAttributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.white]); NSGraphicsContext.restoreGraphicsState()
        let second = bitmap.representation(using: .png, properties: [:])!
        func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
        let firstID = hash(first), secondID = hash(second)
        let botRow: (String, String, String) -> JSON = { id, shape, color in .object(["id": .string(id), "name": .string(id == "preview-a" ? "生活助手" : "设计同事"), "sessionID": .string("preview-session-" + id), "avatarShape": .string(shape), "avatarColor": .string(color), "workspace": .string("/tmp"), "revision": .string("1")]) }
        let rows: JSON = .object(["bots": .array([botRow("preview-a", "triangle", "blue"), botRow("preview-b", "square", "sage")]), "rooms": .array([]), "tasks": .array([]), "activity": .array([])])
        let sessionIndex = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: sessionIndex)
        defer { store.shutdown(); try? FileManager.default.removeItem(at: sessionIndex) }
        var live = false, nextFrame = false, late = false, requests = 0
        var backgroundWork = "", activityTimestamp = Date().timeIntervalSince1970
        var delayed: CheckedContinuation<JSON, Error>?
        store.botTransport = { fields in
            switch fields["action"]?.string {
            case "list": return rows
            case "memory": return .object(["memory": .object(["text": .string(""), "revision": .string("1")])])
            case "operation_snapshot":
                requests += 1
                let id = fields["bot_id"]!.string, sid = fields["session_id"]!.string
                if late { return try await withCheckedThrowingContinuation { delayed = $0 } }
                if !live {
                    var result: [String: JSON] = ["botID": .string(id), "sessionID": .string(sid), "phase": .string("idle")]
                    if !backgroundWork.isEmpty {
                        result["phase"] = .string(backgroundWork == "running" ? "active" : "idle")
                        result["kind"] = .string("background")
                        result["activity"] = .array([
                            .object(["id": .string("background-command"), "kind": .string("background"),
                                "action": .string("run_command"), "status": .string(backgroundWork), "occurredAt": .number(activityTimestamp)]),
                            .object(["id": .string("desktop-observation"), "kind": .string("desktop"), "app": .string("Plaude QA"),
                                "action": .string("observe_window"), "status": .string("completed"), "occurredAt": .number(activityTimestamp - 1)]),
                            .object(["id": .string("browser-observation"), "kind": .string("browser"), "app": .string("localhost"),
                                "action": .string("read_page"), "status": .string("failed"), "occurredAt": .number(activityTimestamp - 2)])
                        ])
                    }
                    return .object(result)
                }
                let data = nextFrame ? second : first, frame = nextFrame ? secondID : firstID
                var result: [String: JSON] = ["botID": .string(id), "sessionID": .string(sid), "executionID": .string("browser-fixture-\(nextFrame ? 2 : 1)"), "phase": .string("active"), "kind": .string("browser"), "frameID": .string(frame), "app": .string("本地测试页面"), "title": .string("Plaude 本地画面测试"), "capturedAt": .number(Date().timeIntervalSince1970)]
                if fields["known_frame_id"]?.string != frame { result["image"] = .string(data.base64EncodedString()) }
                return .object(result)
            default: throw RPCError("Unexpected preview fixture RPC")
            }
        }
        store.isConnected = true; store.mode = .bot; store.page = .conversation
        await store.refreshBotTeam(); let a = store.botCoworkers[0], b = store.botCoworkers[1]; store.sessionID = a.sessionID; store.botInspectorVisible = true
        store.draft = "保留这份草稿和输入框焦点"
        let attachment = Attachment(url: folder.appendingPathComponent("browser-observer-live.log"), block: .object(["type": .string("resource_link"), "uri": .string(folder.appendingPathComponent("browser-observer-live.log").absoluteString), "name": .string("日志")]))
        store.attachments = [attachment]
        let root = NSHostingView(rootView: BotInspectorView(bot: a).environmentObject(store)), web = store.botOperationPresentation.web
        let window = NSWindow(contentRect: .init(x: 80, y: 90, width: 268, height: 670), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let previousApp = NSWorkspace.shared.frontmostApplication
        window.isReleasedWhenClosed = false; window.contentView = root; window.appearance = NSAppearance(named: .aqua)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil); if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { previousApp?.activate(options: []) } }
        @MainActor func wait(_ condition: () async throws -> Bool, line: UInt = #line) async throws {
            for _ in 0..<220 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(30)) }
            throw RPCError("Operation preview did not settle at line \(line)")
        }
        @MainActor func capture(_ name: String, settle: Duration = .milliseconds(180)) async throws {
            try await Task.sleep(for: settle); let host = window.contentView!; host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        let observer = Task { await store.observeBotOperation(a) }
        defer { observer.cancel() }
        try await wait { (try await web.evaluateJavaScript("!!window.plaudeBotOperationReady && !!document.querySelector('.sleep-scene .bot-avatar')")) as? Bool == true }
        try await capture("sidebar-sleeping-light")
        let compactSlot = web.superview
        _ = try await web.evaluateJavaScript("""
        window.documentIdentity='one-kept-document';
        window.framePayloads=0;
        window.originalUpdate=window.plaudeBotOperationUpdate;
        window.plaudeBotOperationUpdate=value=>{
            if(value.imageSrc)window.framePayloads++;
            window.originalUpdate(value);
        };
        void 0
        """)
        backgroundWork = "running"
        try await wait {
            guard store.botOperation.isRunning, !store.botOperation.hasFrame else { return false }
            return (try await web.evaluateJavaScript("!!document.querySelector('.is-working .sleep-actor')&&!document.images.length")) as? Bool == true
        }
        try require(store.botOperation.activity.first?.action == "run_command", "Pictureless work lost the confirmed operation")
        try await capture("sidebar-background-operation")
        // Hold the actual upstream decode to verify that arrival never exposes
        // its loading spinner or an undecoded frame above the sleeping scene.
        _ = try await web.evaluateJavaScript("window.releasePreviewDecode=undefined;window.originalPreviewDecode=HTMLImageElement.prototype.decode;HTMLImageElement.prototype.decode=function(){return new Promise(resolve=>{window.releasePreviewDecode=()=>window.originalPreviewDecode.call(this).then(resolve)})};void 0")
        live = true
        try await wait { (try await web.evaluateJavaScript("typeof window.releasePreviewDecode==='function'")) as? Bool == true }
        let waitingForDecode = try await web.evaluateJavaScript("document.querySelector('main').classList.contains('is-working')&&getComputedStyle(document.querySelector('.preview-layer')).opacity==='0'") as? Bool
        try require(waitingForDecode == true, "Undecoded first frame exposed a loading surface")
        _ = try await web.evaluateJavaScript("HTMLImageElement.prototype.decode=window.originalPreviewDecode;window.releasePreviewDecode();void 0")
        try await wait { guard store.botOperation.frameID == firstID else { return false }; return (try await web.evaluateJavaScript("!!document.querySelector('.has-frame')&&[...document.images].some(i=>i.alt==='操作画面'&&i.naturalWidth===1920)")) as? Bool == true }
        try require(web.superview === compactSlot, "Waking replaced the native preview slot")
        try await wait { abs(Double(web.bounds.width / max(web.bounds.height, 1)) - store.botOperation.aspectRatio) < 0.03 }
        try await capture("sidebar-browser-live")
        _ = try await web.evaluateJavaScript("window.releasePreviewDecode=undefined;window.originalPreviewDecode=HTMLImageElement.prototype.decode;HTMLImageElement.prototype.decode=function(){return new Promise(resolve=>{window.releasePreviewDecode=()=>window.originalPreviewDecode.call(this).then(resolve)})};void 0")
        nextFrame = true
        try await wait { (try await web.evaluateJavaScript("typeof window.releasePreviewDecode==='function'")) as? Bool == true }
        try await wait {
            (try await web.evaluateJavaScript("document.querySelector('main').classList.contains('is-working')&&Number(getComputedStyle(document.querySelector('.preview-layer')).opacity)<0.01")) as? Bool == true
        }
        _ = try await web.evaluateJavaScript("HTMLImageElement.prototype.decode=window.originalPreviewDecode;window.releasePreviewDecode();void 0")
        try await wait { guard store.botOperation.frameID == secondID else { return false }; return (try await web.evaluateJavaScript("[...document.images].some(i=>i.alt==='操作画面'&&i.naturalWidth===640)")) as? Bool == true }
        try require(web.superview === compactSlot, "A frame update replaced the native preview slot")
        let current = web
        store.botOperationExpanded = true
        let expanded = NSHostingView(rootView: ZStack { BotInspectorView(bot: a).frame(width: 268); if store.botOperationExpanded { BotOperationExpandedView(bot: a) } }.environmentObject(store))
        window.setContentSize(.init(width: 1040, height: 680)); window.contentView = expanded
        try await wait { web.bounds.width > 900 }
        try require(current === store.botOperationPresentation.web, "Expanding replaced the WKWebView")
        let expandedIdentity = try await web.evaluateJavaScript("window.documentIdentity") as? String; try require(expandedIdentity == "one-kept-document", "Expanding reloaded the decoded frame buffers")
        try await capture("expanded-live-light")
        live = false
        activityTimestamp = Date().timeIntervalSince1970
        try await wait {
            guard store.botOperation.isRunning, !store.botOperation.hasFrame else { return false }
            return (try await web.evaluateJavaScript("!!document.querySelector('.is-working.expanded')&&!document.images.length")) as? Bool == true
        }
        try await capture("expanded-background-operation", settle: .milliseconds(520))
        backgroundWork = "completed"
        try await wait { !store.botOperation.isRunning && store.botOperation.activity.first?.status == "completed" }
        try require(!store.botOperation.hasFrame, "A completed operation kept an image")
        let framePayloads = try await web.evaluateJavaScript("window.framePayloads") as? Int
        try require(framePayloads == 2, "A metadata or layout change resent already-delivered image data")
        live = true
        window.appearance = NSAppearance(named: .darkAqua)
        try await wait {
            guard store.botOperation.hasFrame else { return false }
            return (try await web.evaluateJavaScript("document.documentElement.dataset.mode==='dark'&&!!document.querySelector('.has-frame')&&getComputedStyle(document.querySelector('.preview-layer')).opacity==='1'")) as? Bool == true
        }
        try await capture("expanded-live-dark")
        store.botOperationExpanded = false
        window.contentView = root; window.setContentSize(.init(width: 268, height: 670))
        try await wait { web.bounds.width < 260 }
        let collapsedIdentity = try await web.evaluateJavaScript("window.documentIdentity") as? String; try require(collapsedIdentity == "one-kept-document", "Collapsing reloaded the document")
        // This fixture replaces its hosting root to exercise expanded layout;
        // compare within the restored root for the subsequent sleep transition.
        let restoredCompactSlot = web.superview
        live = false; backgroundWork = ""
        try await wait { guard !store.botOperation.active else { return false }; return (try await web.evaluateJavaScript("!!document.querySelector('.is-sleeping')&&!document.images.length")) as? Bool == true }
        try require(web.superview === restoredCompactSlot, "Sleeping replaced the native preview slot")
        try await capture("sidebar-sleeping-dark")
        try require(store.draft == "保留这份草稿和输入框焦点" && store.attachments.first?.id == attachment.id && store.sessionID == a.sessionID, "Preview changed the main conversation or draft")
        late = true; try await wait { delayed != nil }; observer.cancel(); store.sessionID = b.sessionID
        let newObserver = Task { await store.observeBotOperation(b) }; defer { newObserver.cancel() }
        delayed?.resume(returning: .object(["botID": .string(a.id), "sessionID": .string(a.sessionID), "phase": .string("active"), "kind": .string("browser"), "frameID": .string(firstID), "image": .string(first.base64EncodedString()), "capturedAt": .number(Date().timeIntervalSince1970)])); delayed = nil; late = false
        try await wait { store.botOperation.botID == b.id }; try require(!store.botOperation.active, "A late frame was assigned to the next coworker")
        let malformed: JSON = .object(["botID": .string(b.id), "sessionID": .string(b.sessionID), "phase": .string("active"), "kind": .string("browser"), "frameID": .string(firstID), "image": .string(second.base64EncodedString()), "capturedAt": .number(Date().timeIntervalSince1970)])
        try require(BotOperationSnapshot.decode(malformed, bot: b, previous: .init()) == nil, "Mismatched image hash reached the renderer")
        let report: [String: Any] = ["passed": true, "scope": "Production AppStore + sidebar/expanded WebKit components with controlled native RPC and a real Ego browser capture", "oneRetainedDocument": true, "oneNativeSlotAcrossSleepAndWake": true, "firstFrameWaitsForDecode": true, "previewFitsActualAspect": true, "decodedFrameSwap": true, "newExecutionResetsDecodeGate": true, "idleRemovesPreviousImages": true, "lateResponseRejected": true, "wrongImageRejected": true, "draftAndAttachmentPreserved": true, "picturelessActivityAndCompletion": true, "noDuplicateImageIPC": true, "requests": requests]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("native-verification.json"))
        print("PASS: Bot Screen pictureless activity, decoded frame swap, deduplicated image IPC, retained expansion, light/dark themes, draft/attachment preservation and stale response isolation")
    }
}
