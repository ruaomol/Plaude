import SwiftUI
import PiKit

/// The authored cels keep their 12 fps rhythm. A separate slow composition
/// motion gives the little objects weight, without moving their bubble/window.
struct ClawdDaydreamScene: View {
    let dream: ClawdDaydream
    var reduced = false
    @Environment(\.locale) private var locale
    @ViewState private var started = Date.now
    @ViewState private var hovered=false
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0/30, paused: reduced)) { time in
            let elapsed=max(0,time.date.timeIntervalSince(started))
            ClawdSpriteStage(layers: ClawdDreamComposition.layers(dream, tick: reduced ? 0:Int(elapsed*12)),
                             motion:.init(dream:dream,time:elapsed,reduced:reduced))
        }.offset(y:hovered && !reduced ? -0.6:0)
            .scaleEffect(hovered && !reduced ? 1.035:1)
            .animation(reduced ? nil:.easeOut(duration:0.22),value:hovered)
            .contentShape(Rectangle()).onHover { hovered=$0 }.modifier(ClawdHoverFeedback())
            .accessibilityLabel(InterfaceLanguage.text(dream.label,locale:locale.identifier))
    }
}

/// Offsets are in authored grid units and scale with the original artwork.
/// A short eased arrival starts at rest; incommensurate cycles avoid a bobbing metronome.
struct ClawdDreamMotion {
    var x=0.0,y=0.0,rotation=0.0
    init() {}
    init(dream:ClawdDaydream,time:Double,reduced:Bool=false) {
        guard !reduced else { return }
        let t=max(0,time),arrival=min(1,t/0.7),gain=arrival*arrival*(3-2*arrival)
        let period:Double,drift:Double,lift:Double,sway:Double
        switch dream {
        case .stars: (period,drift,lift,sway)=(4.8,0.30,0.85,2.2)
        case .moon: (period,drift,lift,sway)=(5.8,0.24,0.65,1.8)
        case .music: (period,drift,lift,sway)=(3.8,0.20,0.35,2.2)
        case .breeze: (period,drift,lift,sway)=(5.2,0.28,0.20,1.8)
        case .coffee: (period,drift,lift,sway)=(5.6,0.18,0.40,1.0)
        case .book: (period,drift,lift,sway)=(5.2,0.22,0.45,1.4)
        case .cookie: (period,drift,lift,sway)=(5.0,0.20,0.40,1.7)
        case .treasure: (period,drift,lift,sway)=(5.6,0.22,0.50,1.5)
        case .bubbles: (period,drift,lift,sway)=(5.4,0.25,0.35,1.2)
        }
        x=sin(t * .pi*2/(period*1.31))*drift*gain
        y=sin(t * .pi*2/period)*lift*gain
        rotation=sin(t * .pi*2/(period*1.13))*sway*gain
    }
}

enum ClawdDreamComposition {
    // Construct and validate each short clip once. Timeline updates select an
    // existing cel; they do not parse art, measure text or regenerate geometry.
    private static let clips:[[ [ClawdSpriteLayer] ]] = ClawdDaydream.allCases.map { dream in
        (0..<96).map { frame in
            func layer(_ sprite:ClawdItemSprite,_ x:Int,_ y:Int,_ opacity:Double=1)->ClawdSpriteLayer {
                .init(sprite:sprite,x:x,y:y,opacity:opacity)
            }
            switch dream {
            case .treasure:
                let turn=[0,0,0,1,2,3,0,0][(frame/4)%8]
                let lift=[0,0,-1,-1,-1,0,0,0][(frame/4)%8]
                return [layer(ClawdItemArt.purse,4,8),layer(ClawdItemArt.coin[turn],18,3+lift)]
            case .coffee:
                return [layer(ClawdItemArt.cup,6,8),layer(ClawdItemArt.steam[(frame/4)%6],10,1,0.85)]
            case .cookie:
                let beat=frame%64
                let y=beat<24 ? 11:beat<28 ? 12:beat<32 ? 14:beat<36 ? 17:19
                return [layer(ClawdItemArt.biscuit,6,5),layer(ClawdItemArt.crumb[(frame/4)%4],25,y,beat<20 ? 0:1)]
            case .music:
                return [layer(ClawdItemArt.turntable[(frame/3)%6],6,6)]
            case .book:
                let beat=frame%72
                let cel=beat<32 ? 0:beat<39 ? 1:beat<44 ? 2:beat<49 ? 3:beat<55 ? 4:0
                return [layer(ClawdItemArt.volume,4,8),layer(ClawdItemArt.page[cel],10,9)]
            case .moon:
                let glow=[0,0,1,1,2,2,1,0,0,3,3,0][(frame/8)%12]
                return [layer(ClawdItemArt.lamp[glow],8,2)]
            case .bubbles:
                let beat=frame%48
                let rise=min(10,beat/3)
                let cel=beat<39 ? (frame/5)%3:3
                return [layer(ClawdItemArt.soapDish,5,17),layer(ClawdItemArt.wand,20,12),layer(ClawdItemArt.soap[cel],13+min(2,beat/16),11-rise,beat>44 ? 0:0.9)]
            case .stars:
                return [layer(ClawdItemArt.starJar[(frame/7)%4],7,5)]
            case .breeze:
                let sway=[0,0,1,2,2,3,1,0,0,0,1,0][(frame/5)%12]
                return [layer(ClawdItemArt.planter,11,14),layer(ClawdItemArt.foliage[sway],8,2)]
            }
        }
    }
    static func layers(_ dream: ClawdDaydream, tick: Int) -> [ClawdSpriteLayer] {
        clips[ClawdDaydream.allCases.firstIndex(of:dream)!][max(0,tick)%96]
    }
}
