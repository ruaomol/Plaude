import PiKit
import AppKit
import JavaScriptCore

/// One reviewed frontend program supplies both the native actor's simulation
/// and the pointer-entry rule used by its bubble. No Swift physics clone.
@MainActor enum ClawdCoopanionRuntime {
    static let context:JSContext? = {
        let root=PlaudeEdition.resourceRoot
        let directory=Bundle.main.resourceURL?.appendingPathComponent("ChatSurface") ?? root.appendingPathComponent(".build/ChatSurface")
        guard let script=try? String(contentsOf:directory.appendingPathComponent("companion-motion.js"),encoding:.utf8),let context=JSContext() else { return nil }
        context.evaluateScript(script)
        return context.exception == nil ? context:nil
    }()
    static func create(_ name:String,_ arguments:[Any]=[])->JSValue? { context?.objectForKeyedSubscript("ClawdCoopanion")?.objectForKeyedSubscript(name)?.call(withArguments:arguments) }
}

@MainActor final class ClawdCoopanionMotion {
    struct Frame {
        let point:CGPoint
        let foot:CGPoint
        let tilt:CGFloat
        let scaleX:CGFloat
        let scaleY:CGFloat
        let mode:String
        let facing:Double
        let velocity:CGPoint
        let sounds:[String]
    }
    private let engine:JSValue
    private var screen:CGRect
    private let scale:CGFloat
    private let offset:CGPoint
    init?(body:CGRect,window:CGRect,screen:CGRect) {
        guard body.width>0,screen.width>100,screen.height>100,screen.intersects(window) else { return nil }
        self.screen=screen;scale=body.width/208;offset=CGPoint(x:body.midX-window.minX,y:body.minY-window.minY)
        guard let engine=ClawdCoopanionRuntime.create("createMotion",[["bounds":["W":screen.width,"H":screen.height,"floorY":screen.height-8,"S":scale],"x":body.midX-screen.minX,"y":screen.maxY-body.minY]]) else { return nil }
        self.engine=engine
    }
    func walk(to origin:CGPoint)->Bool {
        engine.invokeMethod("walk",withArguments:[origin.x+offset.x-screen.minX,screen.maxY-origin.y-offset.y])?.toBool() == true
    }
    func pointer(_ type:String,at point:CGPoint,time:Double,screen newScreen:CGRect,releaseOrigin:CGPoint?=nil)->Frame? {
        if screen != newScreen {
            _=engine.invokeMethod("resize",withArguments:[["W":newScreen.width,"H":newScreen.height,"floorY":newScreen.height-8,"S":scale],screen.minX-newScreen.minX,newScreen.maxY-screen.maxY]);screen=newScreen
        }
        var sample:[String:Any] = ["x":point.x-screen.minX,"y":screen.maxY-point.y,"t":time*1000]
        if let origin=releaseOrigin { sample["position"]=["x":origin.x+offset.x-screen.minX,"y":screen.maxY-origin.y-offset.y] }
        return decode(engine.invokeMethod("pointer",withArguments:[type,sample]))
    }
    func step(_ dt:Double)->Frame? { decode(engine.invokeMethod("step",withArguments:[dt])) }
    func windowOrigin(_ frame:Frame)->CGPoint { CGPoint(x:screen.minX+frame.point.x-offset.x,y:screen.maxY-frame.point.y-offset.y) }
    private func decode(_ value:JSValue?)->Frame? {
        guard let row=value?.toDictionary() as? [String:Any],let x=row["x"] as? Double,let y=row["y"] as? Double,
              let tilt=row["tilt"] as? Double,let sx=row["scaleX"] as? Double,let sy=row["scaleY"] as? Double,
              let mode=row["mode"] as? String,let facing=row["facing"] as? Double,
              [x,y,tilt,sx,sy,facing].allSatisfy(\.isFinite),let foot=row["foot"] as? [String:Double],let fx=foot["x"],let fy=foot["y"],
              let velocity=row["velocity"] as? [String:Double],let vx=velocity["x"],let vy=velocity["y"], [fx,fy,vx,vy].allSatisfy(\.isFinite) else { return nil }
        return .init(point:.init(x:x,y:y),foot:.init(x:fx,y:fy),tilt:tilt,scaleX:max(0.65,min(1.35,sx)),scaleY:max(0.65,min(1.35,sy)),mode:mode,facing:facing,velocity:.init(x:vx,y:-vy),sounds:(row["sounds"] as? [[String:Any]] ?? []).compactMap{$0["name"] as? String})
    }
}

@MainActor final class ClawdCoopanionBubbleHold {
    private let engine=ClawdCoopanionRuntime.create("createBubbleHold")
    func open(at point:CGPoint) { _=engine?.invokeMethod("open",withArguments:[["x":point.x,"y":point.y]]) }
    func containsEntry(_ point:CGPoint,in rect:CGRect)->Bool {
        engine?.invokeMethod("step",withArguments:[["x":point.x,"y":point.y],["left":rect.minX,"right":rect.maxX,"top":rect.minY,"bottom":rect.maxY]])?.toBool() == true
    }
}

@MainActor final class ClawdCoopanionSizeSpring {
    private let spring:JSValue?
    init(_ value:Double) { spring=ClawdCoopanionRuntime.create("springSize",[value]) }
    func set(_ value:Double) { _=spring?.invokeMethod("set",withArguments:[value]) }
    func step(_ dt:Double)->(Double,Bool)? {
        guard let moving=spring?.invokeMethod("step",withArguments:[dt])?.toBool(),let value=spring?.objectForKeyedSubscript("value")?.toDouble(),value.isFinite else { return nil }
        return (value,moving)
    }
}
