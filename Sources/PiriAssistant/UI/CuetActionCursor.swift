import AppKit
import SwiftUI

/// A short-lived input receipt. The orange silhouette is Cuet's own animation.
/// All coordinates below are relative to the tip, including during compression.
enum CuetCursorArt {
    enum Action: Equatable { case click, rightClick, scroll(up: Bool), drag, write }
    // Roughly 23 × 21 points including the outline, before the soft shadow.
    static let scale = 0.65
    static let outlineWidth = 2.9

    static func draw(in ctx: CGContext, art: DuetMarkArt?, action: Action,
                     age: TimeInterval, reduced: Bool, right: Bool, down: Bool) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.scaleBy(x: right ? scale : -scale, y: down ? scale : -scale)
        let time = max(0, age)
        let motion = Motion(action: action, age: time, reduced: reduced, down: down)
        let body = bodyOutline(art: art, action: action, age: time, reduced: reduced, down: down)
        let line = inkOutline(motion)

        let palette = CuetPalette.resolve(isDark: false)
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: CGColor(gray: 0, alpha: 0.22))
        ctx.setLineJoin(.round)
        ctx.setLineWidth(outlineWidth)
        ctx.setStrokeColor(NSColor(palette.raised).cgColor)
        ctx.addPath(body)
        ctx.addPath(line)
        ctx.strokePath()
        ctx.setShadow(offset: .zero, blur: 0)
        ctx.addPath(body)
        ctx.setFillColor(NSColor(palette.clay).cgColor)
        ctx.fillPath()
        ctx.addPath(line)
        ctx.setFillColor(NSColor(palette.ink).cgColor)
        ctx.fillPath()
    }

    // Anchor the tip and deform only the clay silhouette. The same smooth
    // envelope drives the stroke and body, with a short delayed release.
    static func bodyOutline(art: DuetMarkArt?, action: Action, age: TimeInterval, reduced: Bool, down: Bool) -> CGPath {
        let shape = art?.frame(.idle, step: 0).shape.cgPath
            ?? CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 38, height: 38), transform: nil)
        let box = shape.boundingBoxOfPath
        var dx = 0.0, dy = 0.0, tilt = 0.0, stretch = 0.0, scale = 1.0
        if !reduced {
            func beat(_ duration: Double, at start: Double = 0) -> Double {
                let t = (age - start) / duration
                guard 0 < t && t < 1 else { return 0 }
                let s = sin(.pi * t)
                return s * s
            }
            switch action {
            case .click:
                let t = beat(0.21) - 0.34 * beat(0.21, at: 0.17)
                dy = 1.5 * t
                stretch = 0.14 * t
                scale -= 0.05 * t
            case .rightClick:
                let t = beat(0.34)
                dx = -1.9 * t
                tilt = -0.55 * t
                stretch = -0.12 * t
            case .scroll(let up):
                let t = beat(0.31)
                let sign = up == down ? -1.0 : 1.0
                dy = sign * (2.15 * t - 0.6 * beat(0.19, at: 0.24))
                stretch = -0.11 * t
                tilt = sign * t * 0.38
            case .drag:
                let t = beat(0.46)
                dx = 1.45 * t
                stretch = 0.17 * t
                tilt = 0.42 * t
            case .write:
                let t = beat(0.46), flick = sin(age * 4 * .pi / 0.46) * t
                dx = -t
                dy = 1.65 * flick
                tilt = 0.48 * flick
                stretch = 0.09 * flick
                scale += 0.05 * t
            }
        }
        let unit = 23 / max(box.width, box.height, 1) * scale
        var transform = CGAffineTransform(translationX: 17.5 + dx, y: 17 + dy)
            .rotated(by: tilt).scaledBy(x: unit * (1 + stretch), y: unit / (1 + stretch))
            .translatedBy(x: -box.midX, y: -box.midY)
        return shape.copy(using: &transform) ?? shape
    }

    private struct Motion {
        var reach = 0.0
        var lift = 0.0
        var bow = 0.0
        var neck = 0.0

        init(action: Action, age: TimeInterval, reduced: Bool, down: Bool) {
            guard !reduced else { return }
            // Sine squared has zero velocity at both ends. Every pose leaves
            // and returns to the same contour without a pop.
            func pulse(_ duration: Double) -> Double {
                guard age > 0, age < duration else { return 0 }
                let envelope = sin(.pi * age / duration)
                return envelope * envelope
            }
            switch action {
            case .click:
                let t = pulse(0.25)
                reach = -1.0 * t
                lift = 2.6 * t
                bow = 1.9 * t
                neck = 1.1 * t
            case .rightClick:
                let t = pulse(0.35)
                reach = -3.1 * t
                lift = -3.4 * t
                bow = 2.4 * t
                neck = -1.3 * t
            case .scroll(let up):
                let t = pulse(0.31)
                let direction = up == down ? -1.0 : 1.0
                reach = -1.0 * t
                lift = 5.1 * t * direction
                bow = -2.8 * t * direction
            case .drag:
                let t = pulse(0.46)
                reach = 1.6 * t
                lift = -0.9 * t
                bow = -3.2 * t
                neck = -0.7 * t
            case .write:
                let t = pulse(0.46)
                let flick = sin(age * 4 * .pi / 0.46) * t
                reach = -1.8 * t + 0.55 * flick
                lift = 3.1 * flick
                bow = 3.8 * t - 1.4 * flick
                neck = 0.9 * t
            }
        }
    }

    static func inkOutline(for action: Action, age: TimeInterval, reduced: Bool, down: Bool) -> CGPath {
        inkOutline(Motion(action: action, age: age, reduced: reduced, down: down))
    }

    private static func inkOutline(_ motion: Motion) -> CGPath {
        // One closed ribbon: its front tapers into the click hotspot, its tail
        // is the Cuet ink gesture. Both edges use the same deformation field.
        func p(_ x: Double, _ y: Double) -> CGPoint {
            let u = min(1, max(0, (x - 2) / 28))
            let tipWeight = u * u * (3 - 2 * u)
            let midWeight = sin(.pi * u) * u
            let neckWeight = max(0, 1 - abs(x - 10) / 9)
            return CGPoint(x: x + tipWeight * motion.reach,
                           y: y + tipWeight * motion.lift + midWeight * motion.bow + neckWeight * motion.neck)
        }
        let line = CGMutablePath()
        line.move(to: .zero)
        line.addQuadCurve(to: p(14.4, 4.3), control: p(8, 2.1))
        line.addQuadCurve(to: p(9.1, 7.2), control: p(13.9, 5.3))
        line.addCurve(to: p(22.4, 18.2), control1: p(14.6, 13.2), control2: p(16.1, 19.7))
        line.addCurve(to: p(30.4, 15.6), control1: p(26.2, 17.4), control2: p(27.6, 13.2))
        line.addQuadCurve(to: p(30.1, 17.1), control: p(31.4, 16.8))
        line.addCurve(to: p(20.2, 21.4), control1: p(27.8, 16.5), control2: p(26.3, 22.2))
        line.addCurve(to: p(6.9, 9.6), control1: p(14.1, 20.9), control2: p(11.5, 14.9))
        line.addQuadCurve(to: p(4.3, 14.3), control: p(5.4, 13.8))
        line.addQuadCurve(to: .zero, control: p(1.6, 6.7))
        line.closeSubpath()
        return line
    }
}

@MainActor final class CuetActionCursor {
    static let shared = CuetActionCursor()
    private let panel = CursorPanel()
    private let glyph = Glyph()
    private var owner: UUID?
    private var tick: Timer?
    private(set) var hiddenByUs = false
    private var posted: CGPoint?
    private var initialPointer: CGPoint?
    private var lastEvent: TimeInterval = 0
    private var began: TimeInterval = 0

    private init() {
        panel.contentView = glyph
        Task { [weak self] in
            let art = try? await DuetMarkArt.shared.value
            self?.glyph.art = art
        }
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
            name: NSApplication.willTerminateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(stop), name: name, object: nil)
        }
    }

    struct Placement {
        let origin: CGPoint
        let tip: CGPoint
        let right: Bool
        let down: Bool

        init(point: CGPoint, screen: CGRect) {
            right = screen.maxX - point.x >= 27
            down = point.y - screen.minY >= 27
            tip = CGPoint(x: right ? 10 : 42, y: down ? 10 : 42)
            origin = CGPoint(x: point.x - tip.x, y: point.y - (52 - tip.y))
        }
    }

    /// AX never warps the pointer. Borrow its visibility only if the real
    /// cursor overlaps this glyph. A distant user's cursor stays untouched.
    func show(_ action: CuetCursorArt.Action, at point: CGPoint, owner: UUID, physical: Bool) {
        let anchor = PiriGestureGeometry.appKit(point)
        guard point.x.isFinite, point.y.isFinite,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) else {
            cancel(owner: owner)
            return
        }
        guard let live = CGEvent(source: nil)?.location else { stop(); return }
        let distance = hypot(live.x - point.x, live.y - point.y)
        let overlaps = physical || distance <= 23
        if overlaps {
            if !hiddenByUs {
                guard CGDisplayHideCursor(CGMainDisplayID()) == .success else { stop(); return }
                hiddenByUs = true
            }
        } else {
            restore()
        }
        initialPointer = physical ? point : live
        posted = point
        let now = ProcessInfo.processInfo.systemUptime
        if self.owner != owner || action != .drag || glyph.action != .drag { began = now }
        self.owner = owner
        lastEvent = now
        let placement = Placement(point: anchor, screen: screen.frame)
        glyph.placement = placement
        glyph.action = action
        glyph.reduced = CuetMotion.reduced
        glyph.age = now - began
        glyph.needsDisplay = true
        panel.alphaValue = 1
        panel.setFrameOrigin(placement.origin)
        if !panel.isVisible { panel.orderFrontRegardless() }
        guard panel.isVisible else { stop(); return }
        if tick == nil {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.advance() }
            }
            tick = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func stillAtTarget() -> Bool {
        guard let posted, let live = CGEvent(source: nil)?.location else { return false }
        if hiddenByUs {
            guard let initialPointer else { return false }
            return hypot(live.x - initialPointer.x, live.y - initialPointer.y) <= 1
        }
        return hypot(live.x - posted.x, live.y - posted.y) > 23
    }

    private func advance() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastEvent
        guard elapsed < 0.52, panel.isVisible, stillAtTarget() else { stop(); return }
        if !glyph.reduced {
            glyph.age = now - began
            glyph.needsDisplay = true
            if !hiddenByUs { panel.alphaValue = min(1, (0.52 - elapsed) / 0.10) }
        }
    }

    private func restore() {
        guard hiddenByUs else { return }
        CGDisplayShowCursor(CGMainDisplayID())
        hiddenByUs = false
    }

    func cancel(owner: UUID? = nil) {
        if owner == nil || self.owner == owner { stop() }
    }

    @objc private func stop() {
        panel.orderOut(nil)
        restore()
        tick?.invalidate()
        tick = nil
        owner = nil
        posted = nil
        initialPointer = nil
    }

    private final class CursorPanel: NSPanel {
        init() {
            super.init(contentRect: CGRect(x: 0, y: 0, width: 52, height: 52),
                       styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            identifier = .init("CuetActionCursor")
            backgroundColor = .clear
            isOpaque = false
            ignoresMouseEvents = true
            sharingType = .none
            hasShadow = false
            level = .statusBar
            hidesOnDeactivate = false
            isReleasedWhenClosed = false
            animationBehavior = .none
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            setAccessibilityElement(false)
        }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private final class Glyph: NSView {
        var action: CuetCursorArt.Action = .click
        var placement: Placement?
        var age = 0.0
        var reduced = false
        var art: DuetMarkArt?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext, let placement else { return }
            ctx.clear(bounds)
            ctx.translateBy(x: placement.tip.x, y: placement.tip.y)
            CuetCursorArt.draw(in: ctx, art: art, action: action, age: age, reduced: reduced,
                               right: placement.right, down: placement.down)
        }
    }
}
