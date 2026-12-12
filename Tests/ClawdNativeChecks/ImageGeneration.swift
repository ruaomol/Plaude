import AppKit
import WebKit
import PiKit
@testable import Plaude

private final class ImageFixturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class MediaSchemeProbe: NSObject, WKURLSchemeTask {
    let request: URLRequest
    var response: URLResponse?
    var bytes = Data()
    var finished = false
    var failure: Error?

    init(_ url: URL) { request = URLRequest(url: url) }
    func didReceive(_ response: URLResponse) { self.response = response }
    func didReceive(_ data: Data) { bytes.append(data) }
    func didFinish() { finished = true }
    func didFailWithError(_ error: Error) { failure = error }
}

@main struct ImageGenerationChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default, root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let folder = fm.temporaryDirectory.appendingPathComponent("image-generation-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "image-generation-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: folder) }
        let out = root.appendingPathComponent("Artifacts/bot-image-generation-20261118")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let image = folder.appendingPathComponent("generated.jpg")
        try fm.copyItem(at: root.appendingPathComponent("Artifacts/grok-image-20261116/grok-crab-test.jpg"), to: image)
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"))
        defer { store.shutdown() }
        store.sessionID = "image-fixture"; store.workspace = folder.path; store.page = .conversation
        store.isConnected = true; store.isRunning = true
        let user = TranscriptItem(id: "human", kind: .user, text: "画一只橙色小螃蟹和墨绿色茶杯。")
        let tool = TranscriptItem(id: "image", kind: .tool, title: "image_generate", status: "in_progress", input: .object(["prompt": .string("Orange crab and a green tea cup")]))
        store.transcript.items = [user, tool]
        let prefs = InterfacePreferences(defaults: defaults)
        let chat = ChatTranscriptSurface.Coordinator(store: store, botSurface: false)
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(chat, forURLScheme: "plaude-chat"); config.userContentController.add(chat, name: "chat")
        let web = WKWebView(frame: .init(x: 0, y: 0, width: 760, height: 760), configuration: config)
        let window = NSPanel(contentRect: web.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = web; window.level = .floating; window.orderFront(nil); chat.surfaceView = web
        defer { window.orderOut(nil); chat.invalidate() }
        func update(_ dark: Bool = false, _ reduced: Bool = false) {
            chat.update(store: store, preferences: prefs, dark: dark, reducedMotion: reduced, transcriptMode: "normal", bottomInset: 0, dockTopInset: 0)
        }
        func wait(_ label: String, _ test: () async throws -> Bool) async throws {
            for _ in 0..<300 { if (try? await test()) == true { return }; try await Task.sleep(for: .milliseconds(30)) }
            if let state = try? await web.evaluateJavaScript("JSON.stringify({card:document.querySelector('.image-generation')?.outerHTML,images:[...document.querySelectorAll('.image-generation img')].map(i=>({w:i.naturalWidth,complete:i.complete,opacity:getComputedStyle(i.parentElement).opacity})),errors:document.body.innerText.slice(-400)})") { print(state) }
            throw RPCError("Timeout: " + label)
        }
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        func picture(_ name: String, _ target: WKWebView? = nil) async throws {
            let surface = target ?? web
            let configuration = WKSnapshotConfiguration(); configuration.afterScreenUpdates = true
            let shot = try await surface.takeSnapshot(configuration: configuration)
            guard let tiff = shot.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let data = bitmap.representation(using: .png, properties: [:]) else { throw RPCError("Snapshot encoding failed") }
            try data.write(to: out.appendingPathComponent(name + ".png"))
        }
        update(); web.load(URLRequest(url: chat.surfaceURL))
        try await wait("running image card") { try await web.evaluateJavaScript("document.querySelector('.image-generation')?.dataset.state==='running'") as? Bool == true }
        try require((try await web.evaluateJavaScript("!document.querySelector('.image-generation [data-sheet-kind]')&&!document.querySelector('.image-generation .spark-hit')")) as? Bool == true, "Image became an artifact card or spinner")
        try await picture("ui-generating")
        update(true, true)
        try await wait("dark reduced motion") { try await web.evaluateJavaScript("(()=>{const c=document.querySelector('.image-generation');return c?.dataset.dark==='true'&&c.dataset.reduced==='true'&&getComputedStyle(c.querySelector('[data-cds=SkeletonGroup]')).animationName==='none'})()") as? Bool == true }
        try await picture("ui-generating-dark-reduced")
        store.transcript.items[1].status = "completed"
        store.toolPresentations = ["image": .object(["type": .string("image_generation"), "status": .string("completed"), "path": .string(image.path)])]
        store.isRunning = false; update()
        try await wait("real generated image decode") { try await web.evaluateJavaScript("(()=>{const c=document.querySelector('.image-generation'),i=c?.querySelector('.image-generation-open img');return c?.dataset.state==='completed'&&i?.complete&&i.naturalWidth===1024&&Number(getComputedStyle(c.querySelector('.image-generation-open')).opacity)>.99&&Math.abs(c.querySelector('.image-generation-media').getBoundingClientRect().height-Math.min(560,c.clientWidth))<1})()") as? Bool == true }
        try await picture("ui-generated")
        _ = try await web.evaluateJavaScript("document.querySelector('.image-generation-open').click();true")
        try await wait("native preview action") { store.previewFile?.url == image }
        store.previewFile = nil
        web.setFrameSize(.init(width: 390, height: 760)); update()
        try await wait("narrow layout") { try await web.evaluateJavaScript("document.querySelector('.image-generation').getBoundingClientRect().width<=innerWidth&&document.documentElement.scrollWidth<=innerWidth+1") as? Bool == true }
        try await picture("ui-generated-narrow")
        store.transcript.items[1].status = "failed"
        store.toolPresentations = ["image": .object(["type": .string("image_generation"), "status": .string("failed"), "error": .string("图片生成失败，请检查账号额度或连接后再试。")])]
        update()
        try await wait("failed card") { try await web.evaluateJavaScript("document.querySelector('.image-generation')?.dataset.state==='failed'&&!document.querySelector('.image-generation img')") as? Bool == true }
        try await picture("ui-failed-narrow")
        store.sessionID = "other-image-fixture"; store.transcript.items = [user]; store.toolPresentations = [:]; update()
        try await wait("old card removed") { try await web.evaluateJavaScript("document.querySelector('[data-session=other-image-fixture]')&&!document.querySelector('[data-session=other-image-fixture] .image-generation')") as? Bool == true }

        // Exercise the dedicated Bot surface, the native typed completion and
        // actual compositor frames. An image widget in the model alone did
        // not catch the shrink-to-zero flex lane.
        store.mode = .bot; store.sessionID = "bot-image-fixture"; store.isRunning = true
        let edit = TranscriptItem(id: "editable-image", kind: .tool, title: "image_generate", status: "in_progress",
            input: .object(["aspect_ratio": .string("landscape"), "image_url": .string(image.path)]))
        store.transcript.items = [user, edit]
        let botChat = ChatTranscriptSurface.Coordinator(store: store, botSurface: true)
        let botConfig = WKWebViewConfiguration(); botConfig.websiteDataStore = .nonPersistent()
        botConfig.setURLSchemeHandler(botChat, forURLScheme: "plaude-chat"); botConfig.userContentController.add(botChat, name: "chat")
        let botWeb = WKWebView(frame: .init(x: 0, y: 0, width: 760, height: 760), configuration: botConfig)
        let botWindow = ImageFixturePanel(contentRect: botWeb.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        botWindow.isReleasedWhenClosed = false; botWindow.contentView = botWeb; botWindow.level = .floating
        botWindow.orderFront(nil); botChat.surfaceView = botWeb
        defer { botWindow.orderOut(nil); botChat.invalidate() }
        func updateBot(_ dark: Bool = false, _ reduced: Bool = false) {
            botChat.update(store: store, preferences: prefs, dark: dark, reducedMotion: reduced, transcriptMode: "normal", bottomInset: 0, dockTopInset: 0)
        }
        func botCheck(_ script: String) async throws -> Bool { try await botWeb.evaluateJavaScript(script) as? Bool == true }
        updateBot(); botWeb.load(URLRequest(url: botChat.surfaceURL))
        try await wait("Bot inline card at intended 16:9 width") {
            try await botCheck("""
            (()=>{const c=document.querySelector('.image-generation[data-bot=true]'),m=c?.querySelector('.image-generation-media');
            return c?.dataset.state==='running'&&c.dataset.animate==='true'&&c.clientWidth===392&&Math.abs(m.clientHeight-220.5)<1&&
            !document.querySelector('.bot-work-record')&&!c.querySelector('[data-sheet-kind]')})()
            """)
        }
        _ = try await botWeb.evaluateJavaScript("""
        window.generationCard=document.querySelector('.image-generation');window.sweepSamples=[];
        const band=generationCard.querySelector('.cds-skel-sweep-band');requestAnimationFrame(function sample(){
          sweepSamples.push(getComputedStyle(band).transform);if(sweepSamples.length<12)requestAnimationFrame(sample);
        });true
        """)
        try await wait("real Bot sweep frames") { try await botCheck("window.sweepSamples?.length===12&&new Set(sweepSamples).size>1") }
        try await wait("visible Bot sweep band") {
            try await botCheck("Math.abs(new DOMMatrixReadOnly(getComputedStyle(generationCard.querySelector('.cds-skel-sweep-band')).transform).m41)<80")
        }
        try await picture("bot-generating", botWeb)
        _ = try await botWeb.evaluateJavaScript("""
        window.imageRevealFrames=[];requestAnimationFrame(function sample(){
          const m=generationCard.querySelector('.image-generation-media'),b=m.querySelector('.image-generation-open');
          imageRevealFrames.push([m.getBoundingClientRect().height,b?Number(getComputedStyle(b).opacity):0]);
          if(imageRevealFrames.length<95)requestAnimationFrame(sample);
        });true
        """)
        let receipt: JSON = .object(["type": .string("image_generation"), "status": .string("completed"), "path": .string(image.path)])
        store.client.onUpdate?("bot-image-fixture", .object(["sessionUpdate": .string("tool_call_update"),
            "toolCallId": .string(edit.id), "status": .string("completed"),
            "_meta": .object(["plaude": .object(["imagePresentation": receipt])])]))
        try require(store.toolPresentations[edit.id] == receipt, "Typed native image completion waited for history hydration")
        updateBot()
        try await wait("Bot image decoded and revealed in the original node") {
            try await botCheck("""
            (()=>{const c=document.querySelector('.image-generation'),b=c?.querySelector('.image-generation-open'),i=b?.querySelector('img');
            return c===window.generationCard&&c.dataset.state==='completed'&&c.clientWidth===392&&i.naturalWidth===1024&&
            new URL(i.src).host==='generated-image'&&Number(getComputedStyle(b).opacity)>.99&&
            Math.abs(c.querySelector('.image-generation-media').clientHeight-392)<1})()
            """)
        }
        try await wait("Bot image reveal used intermediate paint frames") {
            try await botCheck("imageRevealFrames.some(([h,o])=>h>222&&h<390&&o>0&&o<1)")
        }
        try await picture("bot-generated", botWeb)
        botWindow.makeKeyAndOrderFront(nil)
        botWindow.makeFirstResponder(botWeb)
        _ = try await botWeb.evaluateJavaScript("document.querySelector('.image-generation-open').focus();true")
        try await wait("Keyboard focus reveals real media actions") {
            try await botCheck("document.activeElement.classList.contains('image-generation-open')&&Number(getComputedStyle(document.querySelector('.image-generation-actions')).opacity)>.99")
        }
        _ = try await botWeb.evaluateJavaScript("document.querySelector('.image-generation-open').click();true")
        try await wait("Bot native preview action") { store.previewFile?.url == image }
        store.previewFile = nil
        let oldBotSource = try await botWeb.evaluateJavaScript("document.querySelector('.image-generation img').src") as! String
        let projectedURL = URL(string: oldBotSource)!
        let ownedAsset = MediaSchemeProbe(projectedURL)
        botChat.webView(botWeb, start: ownedAsset)
        try require(ownedAsset.finished && ownedAsset.response?.mimeType == "image/jpeg" && ownedAsset.bytes == Data(contentsOf: image),
                    "Generated media is not the original compressed JPEG")

        store.transcript.items.append(.init(id: "image-answer", kind: .assistant, text: "图片改好了。"))
        store.transcript.items.append(.init(id: "another-image", kind: .tool, title: "image_generate", status: "in_progress"))
        botWeb.setFrameSize(.init(width: 390, height: 760)); updateBot(true, true)
        try await wait("Bot narrow dark reduced motion and retained prior media") {
            try await botCheck("""
            (()=>{const states=[...document.querySelectorAll('.image-generation')],r=states[1],b=r?.querySelector('.cds-skel-sweep-band');
            return states[0]===generationCard&&r?.dataset.state==='running'&&r.dataset.dark==='true'&&r.dataset.animate==='false'&&
            getComputedStyle(b).animationName==='none'&&document.querySelector('.bot-thread').scrollWidth<=innerWidth+1})()
            """)
        }
        try await picture("bot-generating-narrow-dark", botWeb)
        store.client.onUpdate?("bot-image-fixture", .object(["sessionUpdate": .string("tool_call_update"),
            "toolCallId": .string("another-image"), "status": .string("failed"),
            "_meta": .object(["plaude": .object(["imagePresentation": .object([
             "type": .string("image_generation"), "status": .string("cancelled")
            ])])])]))
        store.isRunning = false; updateBot(true, true)
        try await wait("Bot stopped state") { try await botCheck("!!document.querySelector('.image-generation[data-state=stopped]')&&!document.querySelector('.image-generation[data-state=stopped] [data-cds=SkeletonGroup]')") }
        try await picture("bot-stopped-narrow-dark", botWeb)
        store.sessionID = "other-bot-image-fixture"; store.transcript.items = [user]; store.toolPresentations = [:]; updateBot()
        try await wait("Old Bot media is retired") { try await botCheck("document.querySelector('[data-bot-thread=other-bot-image-fixture]')&&!document.querySelector('.image-generation')") }
        let staleAsset = MediaSchemeProbe(projectedURL)
        botChat.webView(botWeb, start: staleAsset)
        try require(staleAsset.failure != nil && staleAsset.bytes.isEmpty, "Old Bot image resource crossed the native session check")

        // The same media component in the actual companion renderer and its
        // generation-fenced native resource/preview bridge. No model/microphone.
        store.mode = .chat
        store.sessionID = "image-fixture"; store.transcript.items = [user, tool]; store.isRunning = true
        let companion = ClawdCompanionTranscript.Coordinator(), small = companion.makeView()
        small.setFrameSize(.init(width:280,height:340))
        let bubble = NSPanel(contentRect:small.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        bubble.isReleasedWhenClosed=false;bubble.contentView=small;bubble.level = .floating;bubble.orderFront(nil)
        var preview:LocalArtifact?
        companion.setPresented(true)
        func updateCompanion(_ dark:Bool=false,_ reduced:Bool=false) {
            companion.update(store:store,session:store.sessionID,dark:dark,reduced:reduced,compact:true,compactTurnID:nil,height:{_ in},read:{},preview:{file,_ in preview=file})
        }
        func waitCompanion(_ label:String,_ script:String) async throws {
            for _ in 0..<300 { if (try? await small.evaluateJavaScript(script)) as? Bool == true { return };try await Task.sleep(for:.milliseconds(30)) }
            throw RPCError("Companion timeout: "+label)
        }
        updateCompanion()
        try await waitCompanion("running inline media", "document.querySelector('.image-generation')?.dataset.state==='running'&&!document.querySelector('.image-generation [data-sheet-kind]')")
        try await picture("pet-generating",small)
        store.transcript.items[1].status="completed";store.isRunning=false
        store.toolPresentations=["image":.object(["type":.string("image_generation"),"status":.string("completed"),"path":.string(image.path)])]
        updateCompanion()
        try await waitCompanion("decoded actual image", "(()=>{const c=document.querySelector('.image-generation'),i=c?.querySelector('img');return c?.dataset.state==='completed'&&i?.naturalWidth===1024&&Number(getComputedStyle(i.parentElement).opacity)>.99&&c.querySelector('.image-generation-media').getBoundingClientRect().height<=201})()")
        try await picture("pet-generated",small)
        let oldSource=try await small.evaluateJavaScript("document.querySelector('.image-generation img').src") as! String
        _ = try await small.evaluateJavaScript("document.querySelector('.image-generation-open').click();true")
        for _ in 0..<100 { if preview != nil { break };try await Task.sleep(for:.milliseconds(20)) }
        try require(preview?.url == image,"Companion image did not open through the native preview")
        preview=nil
        store.sessionID="other-image-fixture";store.transcript.items=[user];store.toolPresentations=[:];updateCompanion()
        try await waitCompanion("new generation", "!document.querySelector('.image-generation')")
        let stale = "(()=>{const u=new URL(" + String(data:try JSONEncoder().encode(oldSource),encoding:.utf8)! + ");window.webkit.messageHandlers.companion.postMessage({action:'file',value:'image',sessionID:'image-fixture',generation:u.searchParams.get('generation')});return true})()"
        _ = try await small.evaluateJavaScript(stale)
        try await Task.sleep(for:.milliseconds(50));try require(preview == nil,"Stale companion image action crossed session identity")
        companion.setPresented(false);small.stopLoading();bubble.orderOut(nil)
        let result: [String: Any] = ["passed": true, "nativeWKWebView": true, "running": true, "completedImageDecoded": true,
            "previewAction": true, "darkAndReducedMotion": true, "narrowLayout": true, "failureState": true, "sessionIsolation": true, "companionInlineMedia": true, "companionPreviewAndGenerationFence": true,
            "botInlineMedia": true, "botSweepAndRevealFrames": true, "botTypedNativeReceipt": true, "botStoppedState": true, "botRetiredResourceRejected": true]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("ui-checks.json"))
        try require(store.previewFile == nil, "Old preview leaked across sessions")
        print("PASS: Chat, Bot and companion inline media; Bot sweep/reveal frames, native completion and cancellation, original 1024px image, preview, dark/reduced motion, 390px and session isolation")
    }
}
