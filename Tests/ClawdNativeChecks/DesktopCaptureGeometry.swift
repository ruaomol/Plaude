import AppKit
@preconcurrency import ScreenCaptureKit

// Only this owned window and its out-of-bounds child are captured/operated.
@MainActor final class GeometryTarget: NSView {
    var hits=0
    override var isFlipped:Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.white.setFill();bounds.fill()
        NSColor.red.setFill();NSRect(x:190,y:18,width:120,height:28).fill()
    }
    override func mouseDown(with event:NSEvent) {
        if NSRect(x:190,y:18,width:120,height:28).contains(convert(event.locationInWindow,from:nil)) { hits+=1 }
    }
}

@main @MainActor enum GeometryFixture {
    static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.regular);app.finishLaunching()
        let folder=URL(fileURLWithPath:CommandLine.arguments[1])
        let window=NSWindow(contentRect:NSRect(x:220,y:220,width:640,height:400),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        window.title="Plaude owned geometry fixture";window.isReleasedWhenClosed=false
        let view=GeometryTarget(frame:NSRect(x:0,y:0,width:640,height:400));view.autoresizingMask=[.width,.height]
        window.contentView=view;window.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
        let child=NSWindow(contentRect:NSRect(x:220,y:window.frame.maxY,width:90,height:32),styleMask:.borderless,backing:.buffered,defer:false)
        child.backgroundColor = .purple;child.isReleasedWhenClosed=false
        window.addChildWindow(child,ordered:.above);child.orderFront(nil)
        var stream:SCStream?
        var streaming=false
        DispatchQueue.main.async { Task {
            // A real concurrent stream exercises capture while sharing, too.
            if let content=try? await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true),
               let own=content.windows.first(where:{$0.windowID == UInt32(window.windowNumber)}) {
                let config=SCStreamConfiguration();config.width=640;config.height=422;config.minimumFrameInterval=CMTime(value:1,timescale:1)
                stream=SCStream(filter:SCContentFilter(desktopIndependentWindow:own),configuration:config,delegate:nil)
                do { try await stream?.startCapture();streaming=true } catch { streaming=false }
            }
        } }
        let timer=Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { _ in
            MainActor.assumeIsolated {
                if (try? String(contentsOf:folder.appendingPathComponent("command"),encoding:.utf8)) == "resize" {
                    try? FileManager.default.removeItem(at:folder.appendingPathComponent("command"))
                    window.setContentSize(NSSize(width:740,height:460))
                }
                let point=window.convertPoint(toScreen:NSPoint(x:250,y:window.contentView!.bounds.height-32))
                let primary=CGDisplayBounds(CGMainDisplayID()).height
                let state:[String:Any]=["pid":Int(ProcessInfo.processInfo.processIdentifier),"window_id":window.windowNumber,"marker":[point.x,primary-point.y],"hits":view.hits,"streaming":streaming,"heartbeat":ProcessInfo.processInfo.systemUptime,"active":app.isActive,"key":window.isKeyWindow,"targetVisible":NSWindow.windowNumber(at:point,belowWindowWithWindowNumber:0)==window.windowNumber]
                if let data=try? JSONSerialization.data(withJSONObject:state) { try? data.write(to:folder.appendingPathComponent("state.json"),options:.atomic) }
            }
        }
        withExtendedLifetime((timer,view,child)) { app.run() }
    }
}
