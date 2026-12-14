import AppKit
import PiriAssistant
import SwiftUI
import PiKit
import ScreenCaptureKit
@testable import Plaude

@main struct DuetHeaderPopupChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let suite = "plaude.duet-popup." + UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { prefs.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:directory) }
        prefs.set("zh-CN",forKey:"interfaceLocale")
        let store = AppStore(starting:false, defaults:prefs, sessionIndexURL:directory.appendingPathComponent("index.json"))
        defer { store.shutdown() }
        let assistant = PlaudeAssistant(profile: store.profile, window: nil, openMain: {})
        store.bindCuet(assistant, openMain: {})
        store.makeConversationVoice = {
            ConversationVoiceController(store: $0, voice: VoiceInput(requestMicrophone: { false }, makeSession: { fatalError("unexpected microphone") }))
        }
        let preferences = InterfacePreferences(defaults:prefs)
        preferences.desktopClawdEnabled = false; preferences.clawdSounds = false; preferences.appearance = "light"
        store.mode = .duet; store.page = .conversation; store.dot.panelOpen = false; store.isConnected = true
        store.sidebarVisible = true
        store.sessionID = "header-popup-fixture"
        store.transcript.items = [.init(id:"a",kind:.user,text:"准备好开始了吗？"),.init(id:"b",kind:.assistant,text:"准备好了。")]
        store.draft = "保留通话弹窗前的草稿"
        let host = NSHostingView(rootView:DotWorkspace { Text($0) }
            .environmentObject(store).environmentObject(preferences).defaultAppStorage(prefs))
        let window = NSWindow(contentRect:CGRect(x:100,y:100,width:760,height:630),
                              styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;window.contentView = host;window.appearance = NSAppearance(named:.aqua)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func nodes(_ object:Any) -> [NSObject] {
            guard let node=object as? NSObject else { return [] }
            let children = (node.responds(to:NSSelectorFromString("accessibilityChildren"))
                ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
            return [node]+(children ?? []).flatMap(nodes)
        }
        func node(_ id:String) -> NSObject? {
            (nodes(window)+nodes(host)).first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) &&
                $0.value(forKey:"accessibilityIdentifier") as? String == id }
        }
        func press(_ id:String) throws {
            guard let n=node(id),(n as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Missing action "+id) }
        }
        func wait(_ label:String,_ match:()->Bool) async throws {
            for _ in 0..<100 {
                if match() { return }
                try await Task.sleep(for:.milliseconds(30))
            }
            throw RPCError("Timeout: "+label)
        }
        func axFrame(_ id:String) -> CGRect? {
            (node(id)?.value(forKey:"accessibilityFrame") as? NSValue)?.rectValue
        }
        let output = URL(fileURLWithPath:".build/duet-header-popup")
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        func still(_ name:String) async throws {
            guard #available(macOS 14.4,*),
                  let captured = try await SCShareableContent.currentProcess.windows.first(where: { $0.windowID==UInt32(window.windowNumber) }) else { return }
            let filter=SCContentFilter(desktopIndependentWindow:captured)
            let config=SCStreamConfiguration()
            config.width=Int(filter.contentRect.width);config.height=Int(filter.contentRect.height);config.showsCursor=false
            let image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
            try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent(name+".png"))
        }
        let open = "duet.mark.call-popup"
        let mark = "duet.mark"
        try await wait("mark",{node(mark) != nil})
        for (name,width) in [("light",760.0),("dark-narrow",340.0)] {
            window.setContentSize(.init(width:width,height:630))
            if name == "dark-narrow" { preferences.appearance="dark";preferences.motion="reduced";window.appearance=NSAppearance(named:.darkAqua) }
            try await Task.sleep(for:.milliseconds(220))
            try press(mark)
            try await wait("open "+name,{node(open) != nil})
            try await Task.sleep(for:.milliseconds(300))
            guard let card=axFrame(open), let anchor=axFrame(mark),
                  card.width <= 218, card.height <= 58, card.minX >= window.frame.minX + 8, card.maxX <= window.frame.maxX - 8,
                  (4...11).contains(anchor.minY-card.maxY),
                  let talk = nodes(node(open)!).first(where: { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) &&
                      $0.value(forKey:"accessibilityIdentifier") as? String == "duet.call.start" }),
                  (talk.value(forKey:"accessibilityFrame") as? NSValue).map({ card.contains($0.rectValue) }) == true else {
                throw RPCError("Popover missed its compact anchor or lost the call action at \(width): \(String(describing:axFrame(open))) vs \(String(describing:axFrame(mark)))")
            }
            try await still(name)
            if name == "light" {
                let escape=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                    windowNumber:window.windowNumber,context:nil,characters:"\u{1B}",charactersIgnoringModifiers:"\u{1B}",isARepeat:false,keyCode:53)!
                NSApp.postEvent(escape,atStart:true)
            } else {
                store.dot.findOpen = true
            }
            try await wait("close "+name,{node(open) == nil})
            guard store.conversationVoice == nil, store.draft == "保留通话弹窗前的草稿" else { throw RPCError("Popover changed call or draft ownership") }
        }
        store.dot.findOpen = false
        try await wait("mark after search", { node(mark) != nil })
        try press(mark)
        try await wait("open for calling", { node(open) != nil })
        try press("duet.call.start")
        try await wait("call opens and popup closes", { store.conversationVoice?.mode == .duet && node(open) == nil })
        guard !store.canSummonAssistant, !assistant.presented, store.draft == "保留通话弹窗前的草稿" else {
            throw RPCError("Duet call opened Cuet or touched the draft")
        }
        store.conversationVoice?.end()
        print("PASS: anchored Duet call popup, 760pt and 340pt, light/dark, Escape/search, voice and draft isolation")
    }
}
