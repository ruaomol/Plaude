import AppKit
import SwiftUI
import WebKit
import ImageIO
import ScreenCaptureKit
import PiKit
@testable import Plaude

@MainActor private final class ChannelMic: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    var continuous = false
    func configureForCall() { continuous = true }
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}
@MainActor private final class ChannelSpeaker: BotVoiceOutput {
    var onSpeaking: ((Bool, String) -> Void)?, onLevel: ((Float) -> Void)?, onError: ((String) -> Void)?
    var lines: [String] = []
    func enqueue(_ text: String, speaker: String) { lines.append(text); onSpeaking?(true, speaker) }
    func stop() { onSpeaking?(false, "") }
    func setMuted(_ muted: Bool) { if muted { stop() } }
}

@main struct DotModeChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.contains("/plaude-probe-"),
              URL(fileURLWithPath: home).resolvingSymlinksInPath().path == fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path,
              !fm.fileExists(atPath: PiRuntime.sessions.path) else { throw RPCError("Isolated home required") }
        try PiRuntime.prepareDirectories()
        let root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let output = root.appendingPathComponent("Artifacts/dot-mode")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let ext = PiRuntime.home.appendingPathComponent("agent/extensions")
        try fm.createDirectory(at: ext, withIntermediateDirectories: true)
        // Extend the isolated provider with one write to the disposable workspace.
        let provider = try String(contentsOf: root.appendingPathComponent("Tests/RuntimeBridge/fixtures/pi-offline-provider.ts"), encoding: .utf8)
        let write = #"const content=context.messages.at(-1)?.role==="user" && input.includes("pots-write") ? [{type:"toolCall",id:"pots-action",name:"write",arguments:{path:"approval-proof.txt",content:"confirmed"}}] : tool?"#
        try provider.replacingOccurrences(of: "const content=tool?", with: write)
            .replacingOccurrences(of: #"stopReason:tool?"#, with: #"stopReason:content[0].type==="toolCall"?"#)
            .write(to: ext.appendingPathComponent("offline.ts"), atomically: true, encoding: .utf8)
        try #"{"defaultProvider":"fixture","defaultModel":"test"}"#.write(to: PiRuntime.home.appendingPathComponent("agent/settings.json"), atomically: true, encoding: .utf8)
        let suite = "plaude-probe-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = PiRuntime.root.appendingPathComponent("probe.json")
        defaults.set("en-US", forKey: "interfaceLocale")
        defaults.set(true, forKey: "independentRuntimeV1")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite) }
        func check(_ ok: Bool, _ label: String) throws {
            if !ok { throw RPCError(label + " " + (store.error ?? "")) }
        }
        for name in DotChannel.glyphs.map({ "channelGlyphLine_" + $0 }) + ["channelGlyphLine_allChannels"] + DotState.shapes.map({ "mascotShape" + $0 }) {
            try check(DotArtwork.catalog?.image(forResource: name) != nil, "Missing artwork " + name)
        }
        for name in ["pg-hand-wave","ObjectChecklist","ObjectQuill"] {
            let clip = await DotDrawingLibrary.shared.animation(name)
            try check(clip?.fps == 12 && clip?.frames.allSatisfy { !$0.ink.isEmpty } == true, "Invalid animation " + name)
        }
        try await store.client.start(executable: PiRuntime.executable)
        store.isConnected = true
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false
        prefs.appearance = "light"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 1280, height: 760), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .aqua); window.acceptsMouseMovedEvents = true
        // Occluded WK views pause their transition clock, including the
        // disclosure being checked here. Never activate the user's desktop.
        window.level = .floating
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func capture(_ name: String, settle: Int = 480) async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(settle))
            guard #available(macOS 14.4, *) else { return }
            let content = try await SCShareableContent.currentProcess
            guard let source = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else { throw RPCError("Missing fixture window") }
            let filter = SCContentFilter(desktopIndependentWindow: source)
            let config = SCStreamConfiguration()
            config.width = Int(filter.contentRect.width); config.height = Int(filter.contentRect.height); config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func wait(_ label: String, _ check: () async throws -> Bool) async throws {
            for _ in 0..<220 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(35)) }
            throw RPCError("Timed out " + label + " " + (store.error ?? ""))
        }
        func web(_ condition: String) async throws -> WKWebView {
            var result: WKWebView?
            try await wait(condition) {
                for view in descendants(host).compactMap({ $0 as? WKWebView }) {
                    if (try? await view.evaluateJavaScript(condition)) as? Bool == true { result = view; return true }
                }
                return false
            }
            return result!
        }
        let sidebar = try await web("!!document.querySelector('.workspace-sidebar-chrome .workspace-mode')")
        func assertNoEntry(_ mode: String) async throws {
            try await wait("No Duet entry in " + mode) {
                try await sidebar.evaluateJavaScript("""
                    document.querySelector('.workspace-sidebar')?.dataset.workspace==='\(mode)' &&
                      !document.querySelector('[data-navigation-action=duet],.duet-mode,[data-navigation-action=dot]') &&
                      document.querySelectorAll('.workspace-mode [role=radio]').length===3
                    """) as? Bool == true
            }
        }
        func duetButton(_ mode: String, width: Int, click: Bool = false, hover: Bool = false) async throws {
            defaults.set(width, forKey: "sidebarPreferredWidth")
            try await wait("Duet header geometry") {
                try await sidebar.evaluateJavaScript("""
                    (()=>{
                        const entry=document.querySelector('.workspace-sidebar-chrome .duet-mode');
                        const group=document.querySelector('.workspace-mode');
                        if(!entry||entry.disabled||innerWidth!==\(width)||entry.closest('[data-workspace]').dataset.workspace!=='\(mode)')return false;
                        const r=entry.getBoundingClientRect(),m=group.getBoundingClientRect();
                        return r.top===10&&r.height===28&&r.width>=20&&r.left>=76&&r.right<=m.left&&
                          document.querySelectorAll('[data-navigation-action=duet]').length===1&&
                          entry.querySelectorAll('svg[data-part=main-channel-mark] path').length===2&&
                          entry.getAttribute('aria-label')==='Duet'
                    })()
                    """) as? Bool == true
            }
            let x = try await sidebar.evaluateJavaScript("(()=>{const r=document.querySelector('.duet-mode').getBoundingClientRect();return r.left+r.width/2})()") as! Double
            let point = sidebar.convert(NSPoint(x:x,y:sidebar.isFlipped ? 24 : sidebar.bounds.height - 24), to:nil)
            guard let frame = host.superview, let target = frame.hitTest(frame.convert(point, from:nil)),
                  target === sidebar || target.isDescendant(of: sidebar) else { throw RPCError("Titlebar intercepted Duet in " + mode + " at " + String(width)) }
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                    context:nil,eventNumber:1,clickCount:type == .mouseMoved ? 0 : 1,pressure:type == .leftMouseDown ? 1 : 0)!
            }
            if hover {
                let motion = try await sidebar.evaluateJavaScript("({button:typeof CSS!=='undefined',reduced:matchMedia('(prefers-reduced-motion:reduce)').matches,hasVector:document.querySelector('.duet-mode svg[data-part=main-channel-mark] path:last-child')!==null})") as! [String:Any]
                try check(motion["hasVector"] as? Bool == true, "Missing original Duet vector for hover")
                try check(motion["button"] as? Bool == true, "Missing titlebar style support")
            }
            if click {
                target.mouseDown(with:mouse(.leftMouseDown))
                target.mouseUp(with:mouse(.leftMouseUp))
            }
        }
        try await assertNoEntry("chat")
        try await capture("entry")
        store.switchMode(.code)
        try await assertNoEntry("code")
        store.switchMode(.bot)
        for width in [200,230,420,288] { try await duetButton("bot",width:width) }
        try await capture("bot-entry")
        store.botSetup.goal = "Keep this draft"
        try await duetButton("bot",width:288,click:true,hover:true)
        try await wait("Duet entry") { store.mode == .duet }
        try check(store.codeProvider == .pi && store.draft.isEmpty, "Duet ownership")
        try await assertNoEntry("duet")
        print("PASS: Bot-only titlebar entry, four widths, native click, hover and reduced motion")
        try await capture("home")
        store.dot.findOpen = true
        _ = try await web("!!document.querySelector('.dot-find input')")
        store.dot.findOpen = false
        store.duetTaskDraft.text = "Save this task draft"
        store.draft = "Unsent channel"
        let channel = DotChannel(name: "tokyo-trip", glyph: "globe", color: .rose)
        store.saveDotChannel(channel, owner: "other")
        try check(store.dot.channels.count == 1, "Wrong owner accepted")
        store.saveDotChannel(channel, owner: store.profile)
        try check(store.draft.isEmpty && store.duetTaskDraft.text.isEmpty && store.dotChannel == channel, "Channel switch")
        store.draft = "Find a hotel near Shinjuku station."
        await store.send()
        try check(store.currentModelID == "fixture:test" && store.transcript.items.last?.text == "Offline test response", "Pi response " + store.currentModelID)
        guard let channelID = store.sessionID else { throw RPCError("No Pi session") }
        let transcript = try await web("!!document.querySelector('html[data-dot=rose] .dot-reply')")
        // Drive the same hosted WK document with disposable native stream rows.
        // The real Pi transcript is restored before checking Find and resuming.
        let original = store.transcript
        func shows(_ test: String) async throws {
            do { try await wait(test) { try await transcript.evaluateJavaScript(test) as? Bool == true } }
            catch {
                let state = try? await transcript.evaluateJavaScript("""
                    JSON.stringify([...document.querySelectorAll('.dot-thread,.dot-work-steps,.dot-reply,.dot-thinking-face,.dot-typing,.activity-group')].map(node=>({
                      type:node.className,image:node.naturalWidth,text:node.innerText.slice(0,240),height:node.offsetHeight,
                      opacity:getComputedStyle(node).opacity,visibility:getComputedStyle(node).visibility
                    })))
                    """)
                throw RPCError(error.localizedDescription + " " + (state as? String ?? ""))
            }
        }
        // React retains the hidden pre-allocation scene. The test must follow
        // the same visible Pi channel, including the exact node being observed.
        try await shows("""
          (() => {
            const scenes = [...document.querySelectorAll('.transcript-scroll')].filter(el => el.getClientRects().length);
            if (scenes.length !== 1 || !scenes[0].querySelector('.dot-reply')) return false;
            window.dotScene = scenes[0]; return true;
          })()
          """)
        let preview = CommandLine.arguments.contains("--preview")
        let animate = try await transcript.evaluateJavaScript("!matchMedia('(prefers-reduced-motion: reduce)').matches") as? Bool == true
        if animate {
            _ = try await transcript.evaluateJavaScript("""
              window.dotSend=[];
              window.dotSendWatch=new MutationObserver(()=>{
                const sent=dotScene.querySelector('[data-message-id="duet-user"] .user-bubble');
                if(!sent)return;
                dotSend=sent.getAnimations({subtree:true}).map(a=>[a.id,a.effect.getTiming().duration,a.effect.getTiming().delay]);
                dotSendWatch.disconnect();
              });
              dotSendWatch.observe(dotScene,{childList:true,subtree:true});
              """)
        }
        store.conversationSendMotion.admitted("duet-user", profile:store.profile, mode:.duet, fromHome:false)
        store.transcript.items = [.init(id: "duet-user", kind: .user, text: "How far is the closest hotel?")]
        store.isRunning = true
        try await shows("dotScene.querySelectorAll('.dot-thread .dot-typing i').length===3")
        try await shows("""
          (()=>{const dots=[...dotScene.querySelectorAll('.dot-typing i')];
          return matchMedia('(prefers-reduced-motion: reduce)').matches||
            dots.map(i=>getComputedStyle(i).animationDelay).join(',')==='0s,0.15s,0.3s'&&
            dots.every(i=>getComputedStyle(i).animationDuration==='1s')})()
          """)
        if animate {
            try await shows("""
              dotSend.some(([id,d])=>id==='duet-lift'&&d===500) &&
              dotSend.some(([id,d])=>id==='duet-fade'&&d===300) &&
              dotSend.some(([id,d,delay])=>id==='duet-character'&&d===320&&delay===28)
              """)
        }
        store.transcript.items.append(.init(id: "duet-thought", kind: .thought, text: "Check the walking route."))
        try await shows("""
          dotScene.querySelector('.dot-work[data-live=true] .dot-thinking-face')?.naturalWidth>0 &&
          dotScene.querySelector('.dot-work-toggle')?.textContent.includes('Thinking it through') &&
          !dotScene.querySelector('.activity-group,.dot-typing,.dot-reply')
          """)
        try await capture("thinking")
        _ = try await transcript.evaluateJavaScript("""
          window.dotStep=dotScene.querySelector('.dot-work-toggle');dotStep.click();
          window.dotReveal=[];
          window.dotWatch=new MutationObserver(()=>{
            const reply=dotScene.querySelector('.dot-reply');
            if(!reply)return;
            window.dotReveal=Object.fromEntries(reply.getAnimations({subtree:true}).map(a=>[a.id,a.effect.getTiming().duration]));
            window.firstDuetWord=reply.querySelector('[data-duet-unit]');
            dotWatch.disconnect();
          });
          dotWatch.observe(dotScene.querySelector('.dot-thread'),{childList:true,subtree:true});
          """)
        try await shows("dotScene.querySelector('.dot-work-steps')?.innerText.includes('walking route')")
        store.transcript.items.append(.init(id: "duet-reply", kind: .assistant, text: "Two"))
        try await shows("dotScene.querySelector('.dot-reply')?.textContent==='Two' && dotStep.ariaExpanded==='true'")
        if animate {
            try await shows("""
              dotReveal['duet-lift']===500 && dotReveal['duet-fade']===300 &&
              dotReveal['duet-open']===450 && dotReveal['duet-word']===320
              """)
        }
        _ = try await transcript.evaluateJavaScript("window.dotAnswer=dotScene.querySelector('.dot-reply');dotStep.click();void 0")
        store.transcript.items[2].text += " minutes away."
        store.isRunning = false
        try await shows("""
          dotScene.querySelector('.dot-reply')===dotAnswer && dotAnswer.textContent==='Two minutes away.' &&
          dotScene.querySelector('.dot-work[data-quiet=true]')?.offsetHeight===0 &&
          !dotScene.querySelector('.dot-typing,.activity-group,.dot-thinking-face')
          """)
        if animate {
            try await shows("dotAnswer.querySelector('[data-duet-unit]')===firstDuetWord && dotAnswer.querySelectorAll('[data-duet-unit]').length===3")
        }
        try await capture("reply")
        store.transcript.items.append(.init(id: "duet-tool", kind: .tool, title: "read", status: "in_progress", input: .object(["path":.string("routes.md")])))
        store.isRunning = true
        try await shows("dotScene.querySelector('.dot-work[data-live=true]')?.textContent.includes('Reading') && dotScene.querySelector('.dot-reply')===dotAnswer")
        _ = try await transcript.evaluateJavaScript("dotScene.querySelector('.dot-work[data-live=true] button').click();void 0")
        try await shows("dotScene.querySelector('.dot-work[data-live=true] .dot-work-steps')?.innerText.includes('routes.md')")
        try await capture("working")
        prefs.motion = "reduced"
        try await shows("document.documentElement.dataset.reducedMotion==='true' && getComputedStyle(dotScene.querySelector('.dot-thinking-face')).animationName==='none'")
        store.transcript.items[3].status = "completed"
        store.transcript.items.append(.init(id:"duet-answer",kind:.assistant,text:"| Place | Walk |\n| --- | --- |\n| Station | 2 min |"))
        store.transcript.items.append(.init(id:"duet-next",kind:.assistant,text:"**East exit**"))
        store.isRunning = false
        try await shows("""
          (()=>{const replies=[...dotScene.querySelectorAll('.dot-reply')];
           return replies.length===3 && replies[0]===dotAnswer && !!replies[1].querySelector('table') &&
           replies[1].dataset.below==='true' && replies[2].dataset.above==='true' &&
           replies[2].querySelector('strong')?.textContent==='East exit' &&
           replies.every(r=>!r.getAnimations().length) && !dotScene.querySelector('.dot-work[data-live=true]')})()
          """)
        try await capture("joined")
        prefs.motion = "system"
        try await shows("document.documentElement.dataset.reducedMotion==='false'")
        if preview && animate {
            // Control the real WebKit animation clock so captured images also
            // show the first frame on slower systems. No app or desktop capture.
            _ = try await transcript.evaluateJavaScript("""
              window.duetPreview=[];
              window.duetCapture=new MutationObserver(()=>{
                for (const a of dotScene.getAnimations({subtree:true})) {
                  if(a.id.startsWith('duet-')&&!duetPreview.includes(a)){
                    a.pause();a.currentTime=0;duetPreview.push(a);
                  }
                }
              });
              duetCapture.observe(dotScene,{childList:true,subtree:true});
              """)
            let url=output.appendingPathComponent("duet-messages.gif")
            let frameCount=42
            guard let gif=CGImageDestinationCreateWithURL(url as CFURL,"com.compuserve.gif" as CFString,frameCount,nil) else {
                throw RPCError("Cannot create Duet motion capture")
            }
            CGImageDestinationSetProperties(gif,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
            store.conversationSendMotion.admitted("preview-user",profile:store.profile,mode:.duet,fromHome:false)
            store.transcript.items=[.init(id:"preview-user",kind:.user,text:"Find my meeting notes.")]
            store.isRunning=true
            try await shows("duetPreview.some(a=>a.id==='duet-character') && !!dotScene.querySelector('.dot-typing')")
            let frameRect = transcript.bounds
            let config=WKSnapshotConfiguration()
            config.rect=CGRect(x:0,y:0,width:frameRect.width,height:min(frameRect.height,350))
            for frame in 0..<frameCount {
                if frame==20 {
                    _ = try await transcript.evaluateJavaScript("duetPreview.forEach(a=>a.finish());duetPreview=[];void 0")
                    store.transcript.items.append(.init(id:"preview-reply",kind:.assistant,text:"The transcript from your 10 am arrived by email."))
                    store.isRunning=false
                    try await shows("duetPreview.filter(a=>a.id==='duet-word').length===9")
                }
                let t=(frame < 20 ? frame : frame-20)*40
                _ = try await transcript.evaluateJavaScript("duetPreview.forEach(a=>a.currentTime=\(t));void 0")
                let image=try await transcript.takeSnapshot(configuration:config)
                guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { throw RPCError("Missing Duet frame") }
                CGImageDestinationAddImage(gif,cg,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:frame==frameCount-1 ? 1.2:0.04]] as CFDictionary)
                if frame==24 || frame==41 {
                    try NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("duet-frame-\(frame).png"))
                }
            }
            _ = try await transcript.evaluateJavaScript("duetCapture.disconnect();duetPreview.forEach(a=>a.finish());void 0")
            guard CGImageDestinationFinalize(gif) else {throw RPCError("Could not finish motion capture")}
        }
        store.transcript = original
        try await shows("dotScene.querySelector('.dot-reply')?.textContent==='Offline test response'")
        try await shows("!dotScene.querySelector('.dot-reply').getAnimations({subtree:true}).some(a=>a.id.startsWith('duet-'))")
        print("PASS: Duet send, typing, mascot, folding, first word, retained stream, live tool, joined table and reduced motion")
        store.dot.findOpen = true
        try await wait("Find field") { try await transcript.evaluateJavaScript("!!document.querySelector('.dot-find input')") as? Bool == true }
        _ = try await transcript.evaluateJavaScript("let field=document.querySelector('.dot-find input');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(field,'hot');field.dispatchEvent(new Event('input',{bubbles:true}));void 0")
        try await wait("Find highlight") { try await transcript.evaluateJavaScript("CSS.highlights.get('dot-current')?.size===1") as? Bool == true }
        try await capture("find")
        _ = try await transcript.evaluateJavaScript("document.querySelector('.dot-find>button').click();void 0")
        try await wait("Find close") { !store.dot.findOpen }
        store.draft = "Unsent follow-up"
        store.duetTaskDraft.text = "Review trip notes"
        await store.startDotTask(owner: store.profile, channelID: channel.id)
        try await wait("Pots reporter") { store.potsJobs.first?.status == "done" }
        try check(store.dotTasks.count == 1 && store.dotTasks.first?.phase == .review && store.sessionID == channelID && store.draft == "Unsent follow-up", "Background job changed selection")
        try check(store.potsJobs.first?.unread == true, "No proactive alert")
        try await capture("attention")
        func actionNodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            let children = (node.responds(to: NSSelectorFromString("accessibilityChildren"))
                ? node.value(forKey:"accessibilityChildren") : node.accessibilityAttributeValue(.children)) as? [Any]
            return [node] + (children ?? []).flatMap(actionNodes)
        }
        func actionCardButton() -> NSObject? {
            (actionNodes(window) + actionNodes(host)).first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier"))
                && $0.value(forKey:"accessibilityIdentifier") as? String == "duet.action.open" }
        }
        try await wait("Duet channel action card") { actionCardButton() != nil }
        guard let open = actionCardButton(), (open as AnyObject).accessibilityPerformPress?() == true else {
            throw RPCError("Duet channel action could not open the real task")
        }
        try await wait("Pots action card open") { store.sessionID == store.dotTasks.first?.id && store.potsJobs.first?.unread == false }
        try check(store.transcript.items.last?.text == "Offline test response", "Missing parked Pi reply")
        let task = store.dotTasks[0]
        try check(store.sidebarHistorySessions.allSatisfy { $0.id != task.id && $0.id != channelID }, "Duet leaked into ordinary history")
        store.toggleDotResolution(task.id)
        try check(store.dotTasks.first?.phase == .done, "Task resolution")
        store.openDotConversation(channelID)
        try await wait("Resume conversation") { store.sessionID == channelID && store.draft == "Unsent follow-up" }
        try await capture("tasks")
        prefs.appearance = "dark"; window.appearance = NSAppearance(named: .darkAqua)
        store.showDotPanel(.make)
        try await capture("make-dark")
        store.openDotChannel(.main)
        try check(store.draft == "Unsent channel" && store.duetTaskDraft.text == "Save this task draft", "Lost pending draft")
        prefs.appearance = "light"
        window.appearance = NSAppearance(named: .aqua)
        store.dot.panelOpen = false
        let mic = ChannelMic(), speaker = ChannelSpeaker()
        let denied = VoiceInput(requestMicrophone: { false }, makeSession: { mic })
        store.makeConversationVoice = { ConversationVoiceController(store: $0, voice: denied, output: speaker) }
        store.startConversationVoice()
        try await wait("Permission denial") { denied.error != nil && !denied.active }
        store.conversationVoice?.end()
        try check(store.draft == "Unsent channel" && !mic.continuous, "Denied mic changed the channel")
        let voice = VoiceInput(requestMicrophone: { true }, makeSession: { mic })
        store.isDictating = true
        store.makeConversationVoice = { ConversationVoiceController(store: $0, voice: voice, output: speaker) }
        store.startConversationVoice()
        try check(store.conversationVoice == nil, "Call overlapped dictation")
        store.isDictating = false
        store.startConversationVoice()
        guard let call = store.conversationVoice else { throw RPCError("Missing Duet call") }
        try await wait("Continuous mic") { mic.continuous && call.started != nil }
        try check(!store.canStartBotVoice && !store.canStartConversationVoice, "Concurrent call admitted")
        mic.onSpeechStart?()
        mic.onPartial?("Plan my week")
        mic.onLevel?(0.07)
        func callControl(_ name: String) -> NSObject? {
            actionNodes(host).first { $0.responds(to: NSSelectorFromString("accessibilityIdentifier")) &&
                $0.value(forKey: "accessibilityIdentifier") as? String == "duet.call." + name }
        }
        func toggle(_ name: String) throws {
            guard let button = callControl(name), (button as AnyObject).accessibilityPerformPress?() == true else {
                throw RPCError("Missing Duet action " + name)
            }
        }
        try check(!call.captions && callControl("caption") == nil && callControl("size") == nil, "Unexpected idle captions or detached call button")
        try toggle("captions")
        try await capture("duet-listening")
        mic.onEndpoint?()
        mic.onUtterance?("Plan my week")
        try await wait("Spoken Pi answer") { !store.busy && call.speaking && speaker.lines.joined(separator: " ") == "Offline test response" }
        try check(store.sessionID != nil && call.session == store.sessionID && store.mode == .duet &&
            store.transcript.items.first?.text == "Plan my week" && store.draft == "Unsent channel" &&
            store.duetTaskDraft.text == "Save this task draft", "Speech displaced draft or created an unrelated session")
        let firstPlayback = speaker.lines
        try await capture("duet-speaking")
        func callFrame(_ name: String) throws -> CGRect {
            guard let value = callControl(name)?.value(forKey: "accessibilityFrame") as? NSValue else {
                throw RPCError("Missing Duet frame " + name)
            }
            return value.rectValue
        }
        let mark = try callFrame("mark")
        let windows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        try toggle("mark")
        try await capture("duet-folding", settle: 40)
        try await capture("duet-folded")
        let folded = try callFrame("mark")
        try check(mark == folded && mark.width == 52 && window.frame.contains(mark) && call.controlsCollapsed &&
                  voice.active && callControl("end") == nil && callControl("caption") == nil &&
                  Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)).isSubset(of: windows),
                  "Folding Duet changed window, mark, or capture")
        try toggle("mark")
        try await capture("duet-opening", settle: 40)
        try await capture("duet-restored")
        let restored = try callFrame("mark")
        try check(restored == mark && call.current && !call.controlsCollapsed && call.captions && callControl("end") != nil,
                  "Restore replaced call")
        let size = host.bounds.size
        window.setContentSize(.init(width: 628, height: 620))
        try await capture("duet-narrow")
        let first = try callFrame("mute"), last = try callFrame("end")
        try check(window.frame.contains(first) && window.frame.contains(last) && first.maxX < last.minX, "Control outside Duet")
        window.setContentSize(size)
        mic.onSpeechStart?()
        try check(!call.speaking, "Playback continued over speech")
        call.toggleMic()
        try check(call.muted && !voice.active, "Mute left capture open")
        let oldFinal = mic.onUtterance
        call.toggleMic()
        try await wait("Unmute") { voice.phase == .listening }
        call.toggleSpeaker()
        oldFinal?("stale after mute")
        mic.onUtterance?("And next week")
        try await wait("Second voice turn") { !store.busy && store.transcript.items.last(where: { $0.kind == .user })?.text == "And next week" }
        try check(speaker.lines == firstPlayback && !store.transcript.items.contains(where: { $0.text.hasPrefix("stale") }), "Stale or muted audio \(firstPlayback) -> \(speaker.lines) / \(store.transcript.items.map(\.text))")
        let marker = PiRuntime.home.appendingPathComponent("agent/prompt-98263")
        let release = PiRuntime.home.appendingPathComponent("agent/release-98263")
        defer { try? Data().write(to:release) }
        mic.onUtterance?("你 fixture 98263")
        try await wait("Scoped voice turn is running") { store.isRunning && fm.fileExists(atPath:marker.path) }
        guard let scoped = store.sessionID else { throw RPCError("Missing Duet voice session") }
        try check(store.client.validateDesktopTurn?(scoped,call.lifetime) == true, "Current Duet voice scope was not admitted")
        try check(store.client.validateDesktopTurn?(scoped,UUID().uuidString) != true, "Unrelated scope was accepted")
        mic.onUtterance?("Queued second phrase")
        try await Task.sleep(for:.milliseconds(140))
        try check(!store.transcript.items.contains(where:{$0.text=="Queued second phrase"}), "Speech during work borrowed the previous turn")
        let stale = mic.onUtterance
        call.end()
        try check(store.client.validateDesktopTurn?(scoped,call.lifetime) != true, "Hangup did not revoke Duet desktop scope")
        try Data().write(to:release)
        try await wait("Prior channel work finishes normally") { !store.busy }
        try check(store.conversationVoice == nil && !voice.active, "Hang up retained mic")
        store.startConversationVoice()
        try await wait("Call in existing session") { voice.phase == .listening }
        try check(speaker.lines == firstPlayback, "Old answer replayed")
        let previous = mic.onUtterance
        let beforeApproval = store.transcript.items
        store.permissions = [.init(rpcID: .string("duet-approval"), params: .object([:]))]
        try await wait("Pause microphone for approval") { store.conversationVoice?.decision == true && !voice.active }
        previous?("approve")
        try check(store.permissions.count == 1 && store.transcript.items == beforeApproval, "Voice answered an approval")
        store.permissions.removeAll()
        try await wait("Resume after approval") { voice.phase == .listening }
        let oldChannel = mic.onUtterance
        try await wait("Channel navigation enabled") { store.canCreateConversation && !store.hasBlockingDialog }
        try check(store.dotConversations(channelID: channel.id).contains(where: { $0.id == channelID }), "Channel fell out of the session index")
        store.openDotConversation(channelID)
        try await wait("Return to original session") { store.sessionID == channelID }
        try check(store.conversationVoice == nil && !voice.active, "Call outlived its channel")
        stale?("stale after end")
        oldChannel?("stale after channel change")
        try await Task.sleep(for: .milliseconds(120))
        try check(store.draft == "Unsent follow-up" && !store.transcript.items.contains(where: { $0.text.hasPrefix("stale") }), "Old mic crossed channels")
        print("PASS: Duet continuous speech through offline Pi, same channel, interrupt, in-window mark, mute, restore, drafts and stale capture rejection")
        store.switchMode(.bot)
        try check(store.isBotHomePage && store.botSetup.goal == "Keep this draft", "Lost Bot home draft")
        let saved = try JSONDecoder().decode([String: SessionMetadata].self, from: Data(contentsOf: index))
        try check(saved[channelID]?.dot?.channelID == channel.id && saved[task.id]?.dot?.resolved == true, "Index persistence")
        let created = try await store.client.request("_plaude/bots", params: ["action": .string("create"),
            "workspace": .string(PiRuntime.workspace.path), "name": .string("Ivy"), "model": .string("fixture:test")])["bot"]
        let bot = BotCoworker(created)
        try await wait("Roster ready") { !store.botWorking }
        await store.refreshBotTeam()
        try await wait("Canonical coworker") { store.activeCoworkers.contains { $0.id == bot.id } }
        await store.openBot(bot.id)
        try check(store.sessionID == bot.sessionID && store.mode == .bot, "Canonical session")
        store.draft = "Keep this Bot draft"
        try await duetButton("bot",width:288,click:true)
        try await wait("Enter from coworker") { store.mode == .duet }
        try await assertNoEntry("duet")
        store.switchMode(.bot)
        try await wait("Return to coworker with draft") { store.mode == .bot && store.sessionID == bot.sessionID && store.draft == "Keep this Bot draft" }
        _ = try store.client.approvalState(sessionID: bot.sessionID, setting: .off)
        let accepted = await store.schedulePots(kind: "bot", target: bot.id, owner: store.profile, text: "pots-write", at: Date.now.addingTimeInterval(1))
        try check(accepted, "Bot job admission")
        store.switchMode(.chat)
        try await wait("Background approval") { store.navigationActivity(bot.sessionID).awaiting }
        let proof = PiRuntime.workspace.appendingPathComponent("approval-proof.txt")
        try check(store.mode == .chat && !fm.fileExists(atPath: proof.path), "Write ran before approval or changed focus")
        guard let requestJob = store.potsJobs.first(where: { $0.session == bot.sessionID }) else { throw RPCError("No Bot job") }
        await store.revealPots(requestJob)
        try check(store.draft == "Keep this Bot draft", "Bot draft changed")
        guard let approval = store.permissions.first else { throw RPCError("No approval card") }
        try check(!store.resolve(approval, optionID: "stale") && store.permissions.count == 1, "Invalid approval consumed request")
        try check(try store.client.approvalState(sessionID: bot.sessionID).mode == .off, "Background policy changed interactive preference")
        try await Task.sleep(for: .milliseconds(500))
        try await capture("bot-approval")
        try check(store.resolve(approval, optionID: "allow_once") && !store.resolve(approval, optionID: "allow_once"), "Stale approval replayed")
        try await wait("Pots Bot reporter") { store.potsJobs.contains { $0.kind == "bot" && $0.status == "done" } }
        try check(try String(contentsOf: proof, encoding: .utf8) == "confirmed", "Approved tool did not run")
        try check(store.transcript.items.last?.text == "Offline test response", "Bot answer")
        print("PASS: canonical Bot in background, real Pi write held until approval, duplicate and invalid options rejected")
        print("PASS: Duet entry, artwork, Pi channel and task sessions, drafts, find and persisted task resolution")
    }
}
