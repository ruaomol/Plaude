import AppKit
import CoreGraphics
import SwiftUI

/// Unified Claude Duet warm terracotta-ink & parchment optical lasso renderer shared by the
/// desktop right-drag lasso and the attachment image preview region lasso.
enum PiriOpticalLassoRenderer {
    private static let outerAura = CGColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 0.34)
    private static let champagneTint = CGColor(srgbRed: 0.961, green: 0.808, blue: 0.737, alpha: 0.28)
    private static let emberTint = CGColor(srgbRed: 0.776, green: 0.380, blue: 0.247, alpha: 0.22)
    private static let contrastHalo = CGColor(srgbRed: 0.078, green: 0.078, blue: 0.075, alpha: 0.38)
    private static let pearlBody = CGColor(srgbRed: 0.984, green: 0.980, blue: 0.965, alpha: 0.96)
    private static let specularCore = CGColor(srgbRed: 1.0, green: 0.992, blue: 0.976, alpha: 0.98)
    private static let enclosedVeil = CGColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 0.085)
    private static let outsideDim = CGColor(srgbRed: 0.078, green: 0.078, blue: 0.075, alpha: 0.22)

    private static let headLight = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            CGColor(srgbRed: 1.0, green: 0.992, blue: 0.976, alpha: 1.0),
            CGColor(srgbRed: 0.961, green: 0.808, blue: 0.737, alpha: 0.82),
            CGColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 0.0)
        ] as CFArray,
        locations: [0, 0.40, 1]
    )

    /// Produces a silky quadratic midpoint spline. Closed paths wrap smoothly across the seam.
    static func smoothedPath(through points: [CGPoint], closed: Bool) -> CGPath? {
        guard points.count > 1, let first = points.first, let last = points.last else { return nil }
        let path = CGMutablePath()
        if closed, points.count >= 3 {
            let startMid = CGPoint(x: (last.x + first.x) * 0.5, y: (last.y + first.y) * 0.5)
            path.move(to: startMid)
            for index in points.indices {
                let control = points[index]
                let next = points[(index + 1) % points.count]
                let mid = CGPoint(x: (control.x + next.x) * 0.5, y: (control.y + next.y) * 0.5)
                path.addQuadCurve(to: mid, control: control)
            }
            path.closeSubpath()
        } else {
            path.move(to: first)
            for index in 1..<(points.count - 1) {
                let control = points[index]
                let next = points[index + 1]
                let mid = CGPoint(x: (control.x + next.x) * 0.5, y: (control.y + next.y) * 0.5)
                path.addQuadCurve(to: mid, control: control)
            }
            path.addLine(to: last)
        }
        return path
    }

    /// Renders the pearlescent optical lasso ribbon into a Core Graphics context.
    /// - Parameters:
    ///   - points: Ordered points in the context's coordinate space.
    ///   - closed: Whether the loop has closed (settled state).
    ///   - cursorTip: Active pointer position while dragging; draws the leading luminous bloom & droplet.
    ///   - bounds: Full view bounds (used when `dimOutsideClosed` is true).
    ///   - displayScale: Scale factor from view units to screen points (pass `1` for 1:1 screen overlays).
    ///   - dimOutsideClosed: When `true` and `closed`, softly dims outside the lasso so the selection lifts off the image.
    ///   - veilOpacity: Multiplier (`0...1`) for the enclosed/outside optical veil (animatable on settle).
    static func draw(
        points: [CGPoint],
        closed: Bool,
        cursorTip: CGPoint?,
        in context: CGContext,
        bounds: CGRect,
        displayScale: CGFloat = 1,
        dimOutsideClosed: Bool = false,
        veilOpacity: CGFloat = 1
    ) {
        guard let path = smoothedPath(through: points, closed: closed) else { return }
        let invScale = 1 / max(0.01, displayScale)
        let clampedVeil = min(1, max(0, veilOpacity))

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        // 1. Subtle enclosed-area presence (dragging) or gentle spotlight lift (closed on image).
        if closed, dimOutsideClosed, clampedVeil > 0.005 {
            context.saveGState()
            let mask = CGMutablePath()
            mask.addRect(bounds)
            mask.addPath(path)
            context.addPath(mask)
            context.setFillColor(outsideDim.copy(alpha: 0.20 * clampedVeil) ?? outsideDim)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
        } else if points.count >= 6, clampedVeil > 0.005 {
            context.saveGState()
            context.addPath(path)
            if !closed { context.closePath() }
            context.setFillColor(enclosedVeil.copy(alpha: (closed ? 0.085 : 0.055) * clampedVeil) ?? enclosedVeil)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
        }

        // 2. Soft terracotta-clay & warm blush dispersion aura, echoing Cuet's Duet ink mark.
        stroke(path, in: context, width: 8.4 * invScale, color: outerAura)
        context.saveGState()
        context.translateBy(x: -0.60 * invScale, y: -0.60 * invScale)
        stroke(path, in: context, width: 4.8 * invScale, color: emberTint)
        context.restoreGState()
        context.saveGState()
        context.translateBy(x: 0.65 * invScale, y: 0.65 * invScale)
        stroke(path, in: context, width: 4.6 * invScale, color: champagneTint)
        context.restoreGState()

        // 3. Contrast shadow rim so the ribbon stays legible on pure white & pure black backgrounds.
        stroke(path, in: context, width: 3.4 * invScale, color: contrastHalo)

        // 4. Luminous pearl body + razor-sharp top-left specular highlight core.
        stroke(path, in: context, width: 2.15 * invScale, color: pearlBody)
        context.saveGState()
        context.translateBy(x: -0.35 * invScale, y: -0.35 * invScale)
        stroke(path, in: context, width: 0.9 * invScale, color: specularCore)
        context.restoreGState()

        // 5. Active leading luminous head & pearl droplet while dragging.
        if !closed, let tip = cursorTip {
            let headLength = 88 * invScale
            if let gradient = headLight,
               let headPath = smoothedPath(through: tail(of: points, length: headLength), closed: false) {
                context.saveGState()
                context.setLineWidth(2.6 * invScale)
                context.addPath(headPath)
                context.replacePathWithStrokedPath()
                context.clip()
                context.drawRadialGradient(
                    gradient,
                    startCenter: tip,
                    startRadius: 0,
                    endCenter: tip,
                    endRadius: headLength,
                    options: []
                )
                context.restoreGState()
            }

            let glowRadius = 5.0 * invScale
            context.setFillColor(outerAura)
            context.fillEllipse(in: CGRect(
                x: tip.x - glowRadius, y: tip.y - glowRadius,
                width: glowRadius * 2, height: glowRadius * 2
            ))
            let coreRadius = 1.9 * invScale
            context.setFillColor(specularCore)
            context.fillEllipse(in: CGRect(
                x: tip.x - coreRadius, y: tip.y - coreRadius,
                width: coreRadius * 2, height: coreRadius * 2
            ))
        }

        context.restoreGState()
    }

    private static func stroke(_ path: CGPath, in context: CGContext, width: CGFloat, color: CGColor) {
        context.addPath(path)
        context.setLineWidth(width)
        context.setStrokeColor(color)
        context.strokePath()
    }

    private static func tail(of points: [CGPoint], length: CGFloat) -> [CGPoint] {
        guard var current = points.last else { return [] }
        var remaining = length
        var result = [current]
        for point in points.dropLast().reversed() {
            let dx = point.x - current.x
            let dy = point.y - current.y
            let distance = hypot(dx, dy)
            if distance > remaining {
                let fraction = remaining / max(0.0001, distance)
                result.append(CGPoint(x: current.x + dx * fraction, y: current.y + dy * fraction))
                break
            }
            remaining -= distance
            result.append(point)
            current = point
        }
        return Array(result.reversed())
    }
}

