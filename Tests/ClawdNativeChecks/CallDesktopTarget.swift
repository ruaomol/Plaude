import AppKit

@MainActor final class DesktopQATarget:NSObject {
    let status=NSButton(title:"尚未验证",target:nil,action:nil)
    @objc func verify(_ sender:Any?) {
        status.title="VERIFIED DESKTOP"
        if let path=Bundle.main.object(forInfoDictionaryKey:"QAOutputPath") as? String {
            try? Data("VERIFIED DESKTOP".utf8).write(to:URL(fileURLWithPath:path))
        }
    }
}

@MainActor final class PixelQATarget:NSView {
    var activate:(()->Void)?
    override func draw(_ dirtyRect:NSRect) { NSColor.systemOrange.setFill();bounds.fill() }
    override func mouseDown(with event:NSEvent) { activate?() }
}

@main struct DesktopQAFixture {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.regular)
        let target=DesktopQATarget(),window=NSWindow(contentRect:NSRect(x:220,y:210,width:520,height:290),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.title="Plaude Desktop QA"
        let button=NSButton(title:"验证桌面控制",target:target,action:#selector(DesktopQATarget.verify(_:)))
        button.frame=NSRect(x:30,y:180,width:290,height:36);target.status.frame=NSRect(x:30,y:30,width:450,height:30)
        window.contentView!.addSubview(button);window.contentView!.addSubview(target.status)
        let pixel=PixelQATarget(frame:NSRect(x:360,y:105,width:110,height:110))
        pixel.activate={
            target.status.title="VERIFIED PIXELS"
            if let path=Bundle.main.object(forInfoDictionaryKey:"QAOutputPath") as? String {
                try? Data("VERIFIED PIXELS".utf8).write(to:URL(fileURLWithPath:path+".pixels"))
            }
        }
        window.contentView!.addSubview(pixel)
        window.makeKeyAndOrderFront(nil)
        if let path=Bundle.main.object(forInfoDictionaryKey:"QAPidPath") as? String {
            try? Data(String(ProcessInfo.processInfo.processIdentifier).utf8).write(to:URL(fileURLWithPath:path))
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+120) { app.terminate(nil) }
        withExtendedLifetime(target) { app.run() }
    }
}
