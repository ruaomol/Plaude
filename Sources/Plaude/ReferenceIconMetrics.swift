import SwiftUI

/// shared-frame Qa/Co/Uo: supported outlines and optical-size/weight mapping.
/// Icons without an original ANIM outline stay still; arbitrary rotations and
/// label scaling are not substitutes for the variable font's own animation.
enum ReferenceIconMetrics {
    static let animated: Set<String> = ["Artifacts","Chart","Chats","Clock","Code","Download","Lightbulb","Palette","Projects","Signpost","Tasks","Tool"]
    static func motion(_ symbol: String, hovered: Bool) -> Animation {
        symbol == "Palette" ? .easeOut(duration:hovered ? 0.8 : 0) : .timingCurve(0.34,1.3,0.64,1,duration:0.3)
    }
    static func weight(_ size: CGFloat) -> Double {
        let sizes: [CGFloat] = [12,16,20,24,28,32], strokes: [Double] = [0.8,1,1.2,1.4,1.6,1.8]
        let index = sizes.indices.min { abs(sizes[$0]-size) == abs(sizes[$1]-size) ? $0 > $1 : abs(sizes[$0]-size) < abs(sizes[$1]-size) } ?? 2
        let master: Double = size <= 18 ? 16 : 20, lower = size <= 18 ? 0.8 : 1.125, upper = size <= 18 ? 1.25 : 1.8
        return (min(700,max(400,400+300*(strokes[index]*master/Double(size)-lower)/(upper-lower)))*10).rounded()/10
    }
}

