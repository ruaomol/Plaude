import Foundation

/// Semantic bindings for the bundled Clawd poses. Delays follow visible motion;
/// changing/hiding a pose discards its pending sounds without another timer.
struct ClawdPoseSoundClock {
    struct Event { let at:Double;let cue:ClawdSoundCue;var value=0 }
    private var asset=""
    private var since=0.0
    private var next=0
    private var lastSnore = -1
    mutating func begin(_ asset:String,at time:Double) { self.asset=asset;since=time;next=0;lastSnore = -1 }
    mutating func clear() { asset="";next=0;lastSnore = -1 }
    mutating func advance(_ now:Double)->[Event] {
        let elapsed=max(0,now-since),events=Self.events(asset)
        var due:[Event]=[]
        while next<events.count,events[next].at<=elapsed { due.append(events[next]);next+=1 }
        if ["clawd-sleeping.svg","clawd-mini-sleep.svg","clawd-idle-doze.svg"].contains(asset) {
            let breath=Int(elapsed/3.2)
            if breath != lastSnore { lastSnore=breath;due.append(.init(at:elapsed,cue:.snore)) }
        }
        return due
    }
    static func events(_ asset:String)->[Event] {
        switch asset {
        case "clawd-react-double-jump.svg":return [.init(at:0.08,cue:.jump),.init(at:0.58,cue:.land),.init(at:0.8,cue:.jump),.init(at:1.35,cue:.land)]
        case "clawd-react-double.svg":return [.init(at:0,cue:.happy)]
        case "clawd-react-left.svg":return [.init(at:0,cue:.wink)]
        case "clawd-react-right.svg":return [.init(at:0,cue:.nod)]
        case "clawd-aegyo-shy.svg":return [.init(at:0,cue:.shy)]
        case "clawd-react-annoyed.svg":return [.init(at:0,cue:.angry)]
        case "clawd-dizzy.svg":return [.init(at:0,cue:.spin)]
        case "clawd-wake.svg":return [.init(at:0.15,cue:.chirps),.init(at:0.9,cue:.shake)]
        case "clawd-idle-yawn.svg":return [.init(at:0.5,cue:.yawn)]
        case "clawd-happy.svg","clawd-mini-happy.svg":return [.init(at:0,cue:.happy)]
        case "clawd-heart-eyes.svg":return [.init(at:0,cue:.love)]
        case "clawd-idle-look.svg":return [.init(at:0.25,cue:.look)]
        case "clawd-idle-reading.svg":return [.init(at:0.25,cue:.hmm)]
        case "clawd-idle-low-battery.svg":return [.init(at:0.2,cue:.shiver)]
        case "clawd-idle-bubble.svg":return [.init(at:0.2,cue:.blub),.init(at:0.6,cue:.blub),.init(at:1,cue:.blub)]
        case "clawd-headphones-groove.svg":return [.init(at:0.15,cue:.dance)]
        case "clawd-collapse-sleep.svg","clawd-idle-collapse.svg","clawd-mini-enter-sleep.svg":return [.init(at:0.5,cue:.land)]
        case "clawd-error.svg":return [.init(at:0,cue:.sad)]
        default:return []
        }
    }
}
