import Foundation
import CoreGraphics

/// A small, damped native-window spring. Centre/top coordinates keep Clawd's
/// anchor fixed as the wings open. Retarget with the sampled velocity, so an
/// interrupted expansion continues from its actual position and momentum.
struct ClawdCallIslandSpring {
    enum Anchor {
        case topCenter,centerLeft,centerRight
        var factors:SIMD2<Double> {
            switch self { case .topCenter: .init(0.5,1);case .centerLeft: .init(0,0.5);case .centerRight: .init(1,0.5) }
        }
    }
    struct Sample {
        let position: SIMD4<Double>
        let velocity: SIMD4<Double>
        let anchor:Anchor
        var frame: CGRect {
            CGRect(x:position.x-position.z*anchor.factors.x,y:position.y-position.w*anchor.factors.y,width:max(1,position.z),height:max(1,position.w))
        }
        func velocity(for next:Anchor)->SIMD4<Double> {
            let delta=next.factors-anchor.factors
            return .init(velocity.x+delta.x*velocity.z,velocity.y+delta.y*velocity.w,velocity.z,velocity.w)
        }
    }
    private let origin: SIMD4<Double>
    private let initialVelocity: SIMD4<Double>
    private let target: SIMD4<Double>
    private let began: Double
    private let anchor:Anchor
    init(frame: CGRect, target: CGRect, velocity: SIMD4<Double> = .zero, at time: Double,anchor:Anchor = .topCenter) {
        self.anchor=anchor
        origin=Self.coordinates(frame,anchor);self.target=Self.coordinates(target,anchor)
        initialVelocity=velocity;began=time
    }
    private static func coordinates(_ frame: CGRect,_ anchor:Anchor) -> SIMD4<Double> {
        SIMD4(Double(frame.minX)+Double(frame.width)*anchor.factors.x,Double(frame.minY)+Double(frame.height)*anchor.factors.y,Double(frame.width),Double(frame.height))
    }
    func sample(at time: Double) -> Sample {
        let t=max(0,time-began),frequency=24.0,damping=0.8
        let decay=frequency*damping,wave=frequency*sqrt(1-damping*damping)
        let a=origin-target,b=(initialVelocity+a*decay)/wave
        let sine=sin(wave*t),cosine=cos(wave*t),envelope=exp(-decay*t)
        let displacement=(a*cosine+b*sine)*envelope
        let velocity=((b*wave-a*decay)*cosine-(a*wave+b*decay)*sine)*envelope
        return Sample(position:target+displacement,velocity:velocity,anchor:anchor)
    }
    func settled(at time: Double) -> Bool {
        let current=sample(at:time)
        return time-began>=0.75 || (0..<4).allSatisfy { abs(current.position[$0]-target[$0])<0.12 && abs(current.velocity[$0])<1.2 }
    }
}
