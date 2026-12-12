import AppKit
import WebKit

/// Owned AppKit surfaces for the real AX adapter check. Never activates itself.
@main @MainActor struct AgentDesktopFixture {
    @MainActor final class Target: NSObject {
        var count = 0
        let status: NSTextField
        init(_ status:NSTextField) { self.status = status }
        @objc func increment() { count += 1; status.stringValue = "Count \(count)" }
    }
    static func main() {
        let foreground = CommandLine.arguments.contains("--foreground")
        let app = NSApplication.shared; app.setActivationPolicy(foreground ? .regular:.accessory)
        app.finishLaunching()
        if foreground {
            let menu = NSMenu(), edit = NSMenu(title:"Edit"), item = NSMenuItem(title:"Edit",action:nil,keyEquivalent:"")
            edit.addItem(withTitle:"Paste",action:Selector(("paste:")),keyEquivalent:"v")
            edit.addItem(withTitle:"Select All",action:Selector(("selectAll:")),keyEquivalent:"a")
            item.submenu=edit;menu.addItem(item);app.mainMenu=menu
        }
        var inputSources = Set<Int64>()
        let observe:(NSEvent)->Void = { event in
            if let source = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) { inputSources.insert(source) }
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching:[.mouseMoved,.leftMouseDown,.leftMouseUp,.leftMouseDragged,.rightMouseDown,.rightMouseUp,.rightMouseDragged],handler:observe)
        let local = NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.leftMouseDown,.leftMouseUp,.leftMouseDragged,.rightMouseDown,.rightMouseUp,.rightMouseDragged]) { event in observe(event); return event }
        var windows:[NSWindow] = [], targets:[Target] = []
        for (index,name) in ["A","B"].enumerated() {
            let window = NSWindow(contentRect:NSRect(x:70+index*360,y:160,width:340,height:220),styleMask:[.titled],backing:.buffered,defer:false)
            window.title = "Agent Desktop Fixture \(name)"
            let status = NSTextField(labelWithString:"Count 0"); status.frame = NSRect(x:20,y:145,width:270,height:24)
            let target = Target(status); targets.append(target)
            let button = NSButton(title:"Increment \(name)",target:target,action:#selector(Target.increment)); button.frame = NSRect(x:20,y:90,width:160,height:34)
            let input = NSTextField(frame:NSRect(x:20,y:40,width:290,height:28)); input.placeholderString = "Input \(name)"; input.setAccessibilityLabel("Input \(name)")
            for view in [status,button,input] { window.contentView?.addSubview(view) }
            window.orderBack(nil); windows.append(window)
        }
        let browser=WKWebView(frame:NSRect(x:0,y:0,width:340,height:220))
        let webWindow=NSWindow(contentRect:NSRect(x:790,y:160,width:340,height:220),styleMask:[.titled],backing:.buffered,defer:false)
        webWindow.title="Agent Desktop WebKit Fixture";webWindow.contentView=browser
        browser.loadHTMLString("<html><body><button aria-label='Web increment' onclick='window.fixtureCount++;document.querySelector(\"#count\").textContent=window.fixtureCount'>Increment</button><input aria-label='Web input' id='value'><p id='count'>0</p><script>window.fixtureCount=0</script></body></html>",baseURL:nil)
        webWindow.orderBack(nil);windows.append(webWindow)
        let path = URL(fileURLWithPath:CommandLine.arguments[1])
        var sample=0,webState:[String:Any]=[:],readingWeb=false
        var activated = false
        func publish() {
            if foreground && app.isActive && !activated {
                activated = true; webWindow.makeKeyAndOrderFront(nil)
            }
            sample += 1
            let data:[String:Any] = ["sample":sample,"pid":getpid(),"windows":windows.map { ["id":"w-\($0.windowNumber)","title":$0.title] },"counts":targets.map(\.count),"web":webState,"frontPID":NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,"frontName":NSWorkspace.shared.frontmostApplication?.localizedName ?? "","pointer":[NSEvent.mouseLocation.x,NSEvent.mouseLocation.y],"pointerEventSourcePIDs":Array(inputSources)]
            if let raw = try? JSONSerialization.data(withJSONObject:data) { try? raw.write(to:path,options:.atomic) }
            if !readingWeb {
                readingWeb=true
                browser.evaluateJavaScript("JSON.stringify({ready:document.readyState==='complete',count:window.fixtureCount??0,value:document.querySelector('#value')?.value??'',focused:document.activeElement?.id??''})") { value,_ in
                    if let text=value as? String,let data=text.data(using:.utf8),let state=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] { webState=state }
                    readingWeb=false
                }
            }
        }
        publish()
        let timer = Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { _ in MainActor.assumeIsolated { publish() } }
        app.deactivate()
        app.run(); timer.invalidate()
        if let global { NSEvent.removeMonitor(global) }; if let local { NSEvent.removeMonitor(local) }
        withExtendedLifetime(targets) {}
    }
}
