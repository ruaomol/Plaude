import SwiftUI

/// Presentation readiness only. A document must commit the current native
/// snapshot before it can uncover the workspace; old documents cannot do so.
@MainActor final class BotSurfaceReadiness {
    private(set) var token = UUID().uuidString
    private var scope = ""
    private var rendered = false
    private var restoring = false
    var onChange: ((Bool) -> Void)?

    func update(scope: String, restoring: Bool = false) {
        let changed = self.scope != scope || restoring && !self.restoring
        self.restoring = restoring
        guard changed else { return }
        self.scope = scope
        reset()
    }
    func reset() {
        token = UUID().uuidString; rendered = false
        notify(false)
    }
    func receive(_ value: String) {
        guard value == token, !rendered else { return }
        rendered = true; notify(true)
    }
    func fail() { rendered = true; notify(true) }
    private func notify(_ value: Bool) {
        let owner = token
        // NSViewRepresentable updates must not synchronously publish ViewState.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.token == owner, self.rendered == value else { return }
            self.onChange?(value)
        }
    }
}

/// Keep the actual editors and WebKit documents mounted during first paint.
/// There is no minimum display time and no delay in receiving streamed text.
struct BotLoadingRegion<Content: View>: View {
    var active: Bool
    @ViewBuilder var content: Content
    @Environment(\.plaudeReduceMotion) private var reduced

    var body: some View {
        content
            .opacity(active ? 0 : 1)
            .allowsHitTesting(!active)
            .accessibilityHidden(active)
            .overlay {
                if active {
                    BotLoadingPresence().frame(width: 58, height: 58)
                        .accessibilityLabel(InterfaceLanguage.text("正在加载"))
                        .transition(reduced ? .identity : .asymmetric(insertion: .identity, removal: .opacity.combined(with: .scale(scale: 0.86))))
                }
            }
            .animation(reduced ? nil : .easeOut(duration: 0.2), value: active)
    }
}

private struct BotLoadingPresence: View {
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var entered = false
    var body: some View {
        BotLoadingRing()
            .opacity(entered ? 1 : 0)
            .scaleEffect(entered ? 1 : 0.82)
            .blur(radius: entered ? 0 : 1.2)
            .onAppear {
                withAnimation(reduced ? nil : .timingCurve(0.2, 0.75, 0.25, 1, duration: 0.26)) { entered = true }
            }
    }
}

/// A clay torus with real thickness and a fixed light. Rotating the geometry,
/// rather than a flat gradient, keeps the opening and shaded rim continuous.
struct BotLoadingRing: View {
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @ViewState private var origin = Date()
    var time: Double? = nil // deterministic preview / frame verification

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced || time != nil)) { tick in
            let elapsed = reduced ? 0 : time ?? tick.date.timeIntervalSince(origin)
            Canvas { context, size in
                BotRingGeometry.draw(in: &context, size: size, time: elapsed, dark: scheme == .dark)
            }
        }.allowsHitTesting(false)
    }
}

enum BotRingGeometry {
    private struct Vector {
        var x: Double, y: Double, z: Double
    }
    private struct Rotation {
        let cx: Double, sx: Double, cy: Double, sy: Double, cz: Double, sz: Double
        init(x: Double, y: Double, z: Double) {
            cx = cos(x); sx = sin(x); cy = cos(y); sy = sin(y); cz = cos(z); sz = sin(z)
        }
        func apply(_ p: Vector) -> Vector {
            let y1 = p.y * cx - p.z * sx, z1 = p.y * sx + p.z * cx
            let x2 = p.x * cy + z1 * sy, z2 = -p.x * sy + z1 * cy
            return Vector(x: x2 * cz - y1 * sz, y: x2 * sz + y1 * cz, z: z2)
        }
    }
    private struct Face { let points: [Vector], normal: Vector }
    private static let faces: [Face] = {
        let around = 80, tube = 48
        func point(_ u: Double, _ v: Double) -> Vector {
            Vector(x: (18 + 4.7 * cos(v)) * cos(u), y: (18 + 4.7 * cos(v)) * sin(u), z: 4.7 * sin(v))
        }
        return (0..<around).flatMap { i in (0..<tube).map { j in
            let u = Double(i) * 2 * .pi / Double(around), v = Double(j) * 2 * .pi / Double(tube)
            let du = 2 * .pi / Double(around), dv = 2 * .pi / Double(tube)
            return Face(points: [point(u,v), point(u+du,v), point(u+du,v+dv), point(u,v+dv)],
                        normal: Vector(x: cos(u+du/2)*cos(v+dv/2), y: sin(u+du/2)*cos(v+dv/2), z: sin(v+dv/2)))
        }}
    }()

    static func draw(in context: inout GraphicsContext, size: CGSize, time: Double, dark: Bool) {
        let tilt = 0.42 + sin(time * 0.7) * 0.12, yaw = -0.3 + time * 0.68, roll = -0.22 + sin(time * 0.45) * 0.12
        let scale = min(size.width, size.height) / 58 * (1 + sin(time * 1.8) * 0.035)
        let rotation = Rotation(x: tilt, y: yaw, z: roll)
        let projected = faces.map { face in
            let points = face.points.map(rotation.apply)
            return (points: points, normal: rotation.apply(face.normal), depth: points.reduce(0) { $0 + $1.z })
        }.sorted { $0.depth < $1.depth }
        for face in projected {
            guard face.normal.z > -0.12 else { continue }
            var path = Path()
            for (index, point) in face.points.enumerated() {
                let perspective = 150 / (150 - point.z)
                let p = CGPoint(x: size.width / 2 + point.x * scale * perspective, y: size.height / 2 + point.y * scale * perspective)
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            let light = max(0, -face.normal.x * 0.35 - face.normal.y * 0.48 + face.normal.z * 0.8)
            let shade = 0.69 + light * 0.39 + (dark ? 0.04 : 0)
            let color = Color(red: min(1, 0.851 * shade), green: min(1, 0.467 * shade), blue: min(1, 0.341 * shade))
            // A subpixel seam fill keeps the small mesh matte and continuous.
            context.stroke(path, with: .color(color), lineWidth: 0.35)
            context.fill(path, with: .color(color))
        }
    }
}
