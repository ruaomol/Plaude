// Reused from Piri / Reused / DesktopWindowFeedback.swift. Original sweep and timing; Plaude soft clay #E59A79.
import AppKit
import Metal
import MetalKit
import QuartzCore

/// Keeps the light flowing from its opening sweep through the final fade.
struct DesktopWindowHaloMotion: Equatable, Sendable {
    static let introDuration: TimeInterval = 0.88
    static let minimumFinishHold: TimeInterval = 1.60
    static let postSettleLinger: TimeInterval = 0.35
    static let dissolveDuration: TimeInterval = 0.32
    static let pulseDuration: TimeInterval = 0.58
    static let reducedFadeInDuration: TimeInterval = 0.16
    static let reducedFadeOutDuration: TimeInterval = 0.18
    private static let recoveryDuration: TimeInterval = 0.16

    struct Recovery: Equatable, Sendable {
        let startedAt: TimeInterval
        let visibility: Float
    }

    enum State: Equatable, Sendable {
        case hidden
        case active(startedAt: TimeInterval, finishAt: TimeInterval?, recovery: Recovery?)
        case dissolving(startedAt: TimeInterval, dissolveStartedAt: TimeInterval, startVisibility: Float)
    }

    struct Sample: Equatable, Sendable {
        let age: Float
        let visibility: Float
        let isVisible: Bool
        let needsFrames: Bool
        let pulseAge: Float
        let pulseAngle: Float
        let pulseStrength: Float
    }

    private(set) var state: State = .hidden
    private var pulseStartedAt: TimeInterval?
    private var pulseAngle: Float = 0
    private var pulseStrength: Float = 0

    mutating func activate(at now: TimeInterval, sameWindow: Bool, reduceMotion: Bool) {
        if sameWindow {
            switch state {
            case .active(let startedAt, _, let recovery):
                state = .active(startedAt: startedAt, finishAt: nil, recovery: recovery)
                return
            case .dissolving(let startedAt, _, _):
                let current = sample(at: now, reduceMotion: reduceMotion)
                if current.isVisible {
                    let recovery = Recovery(startedAt: now, visibility: current.visibility)
                    state = .active(startedAt: startedAt, finishAt: nil, recovery: recovery)
                    return
                }
            case .hidden:
                break
            }
        }
        state = .active(startedAt: now, finishAt: nil, recovery: nil)
        pulseStartedAt = nil
        pulseStrength = 0
    }

    mutating func triggerPulse(angle: Float, strength: Float = 1.0, at now: TimeInterval) {
        guard case .active = state else { return }
        pulseStartedAt = now
        pulseAngle = angle
        pulseStrength = min(1.35, max(0.25, strength))
    }

    mutating func finishGracefully(at now: TimeInterval, reduceMotion: Bool) {
        guard case .active(let startedAt, let existingFinish, let recovery) = state else { return }
        if reduceMotion {
            beginDissolve(at: now, reduceMotion: true)
            return
        }
        let desiredFinish = max(now + Self.postSettleLinger, startedAt + Self.minimumFinishHold)
        let finishAt = existingFinish.map { min($0, desiredFinish) } ?? desiredFinish
        state = .active(startedAt: startedAt, finishAt: finishAt, recovery: recovery)
    }

    mutating func beginDissolve(at now: TimeInterval, reduceMotion: Bool) {
        guard case .active(let startedAt, _, _) = state else { return }
        let current = sample(at: now, reduceMotion: reduceMotion)
        state = current.visibility > 0.002
            ? .dissolving(startedAt: startedAt, dissolveStartedAt: now, startVisibility: current.visibility)
            : .hidden
    }

    mutating func reset() {
        state = .hidden
        pulseStartedAt = nil
        pulseStrength = 0
    }

    mutating func advance(at now: TimeInterval, reduceMotion: Bool) -> Sample {
        if case .active(let startedAt, let finishAt?, _) = state, now >= finishAt {
            let current = sample(at: finishAt, reduceMotion: reduceMotion)
            state = .dissolving(startedAt: startedAt, dissolveStartedAt: finishAt, startVisibility: current.visibility)
        }
        let result = sample(at: now, reduceMotion: reduceMotion)
        if !result.isVisible {
            reset()
        }
        return result
    }

    func sample(at now: TimeInterval, reduceMotion: Bool) -> Sample {
        let pulseAge = pulseStartedAt.map { Float(max(0, now - $0) / Self.pulseDuration) } ?? 1
        let pulseActive = !reduceMotion && pulseAge < 1
        func visibleSample(age: Float, visibility: Float, animating: Bool) -> Sample {
            Sample(age: age, visibility: visibility, isVisible: true, needsFrames: animating || pulseActive,
                   pulseAge: pulseActive ? pulseAge : 1, pulseAngle: pulseAngle,
                   pulseStrength: pulseActive ? pulseStrength : 0)
        }

        switch state {
        case .hidden:
            break
        case .active(let startedAt, let finishAt, let recovery):
            let age = Float(max(0, now - startedAt))
            let fade = reduceMotion ? Self.ease(age / Float(Self.reducedFadeInDuration)) : 1
            let restore = recovery.map { saved in
                Self.mix(saved.visibility, 1, Self.ease(Float((now - saved.startedAt) / Self.recoveryDuration)))
            } ?? 1
            return visibleSample(age: age, visibility: fade * restore,
                                 animating: !reduceMotion || fade < 1 || restore < 1 || finishAt != nil)
        case .dissolving(let startedAt, let dissolveStartedAt, let startVisibility):
            let duration = reduceMotion ? Self.reducedFadeOutDuration : Self.dissolveDuration
            let progress = Float((now - dissolveStartedAt) / duration)
            let visibility = startVisibility * (1 - Self.ease(progress))
            if visibility > 0.002 {
                return visibleSample(age: Float(max(0, now - startedAt)), visibility: visibility, animating: true)
            }
        }

        return Sample(age: 0, visibility: 0, isVisible: false, needsFrames: false,
                      pulseAge: 1, pulseAngle: 0, pulseStrength: 0)
    }

    static func ease(_ progress: Float) -> Float {
        let t = min(1, max(0, progress))
        return t * t * (3 - 2 * t)
    }

    static func mix(_ start: Float, _ end: Float, _ progress: Float) -> Float {
        start + (end - start) * progress
    }
}

/// Restrained clay opening sweep variations that all settle into the same flowing perimeter halo.
enum DesktopWindowSweepStyle: UInt32, CaseIterable, Sendable {
    case orbitalArc = 0
    case diagonalCurtain = 1
    case radialBloom = 2
    case verticalWash = 3
    case dualConverge = 4

    static func random(excluding previous: Self?) -> Self {
        let pool = allCases.filter { $0 != previous }
        return pool.randomElement() ?? .orbitalArc
    }
}

private struct WindowHaloUniforms {
    var panelSize: SIMD2<Float>
    var windowSize: SIMD2<Float>
    var direction: SIMD2<Float>
    var cornerRadius: Float
    var sweep: Float
    var gather: Float
    var phase: Float
    var visibility: Float
    var pulseAge: Float
    var pulsePosition: Float
    var pulseStrength: Float
    var intensity: Float
    var sweepStyle: UInt32

    var perimeterOnly: Bool { gather >= 1 }

    init(panelSize: CGSize, windowSize: CGSize, origin: SIMD2<Float>, age: Float, animate: Bool,
         visibility: Float, pulseAge: Float, pulseAngle: Float, pulseStrength: Float, intensity: Float,
         sweepStyle: DesktopWindowSweepStyle = .orbitalArc) {
        self.panelSize = SIMD2(Float(panelSize.width), Float(panelSize.height))
        self.windowSize = SIMD2(Float(windowSize.width), Float(windowSize.height))
        let half = self.windowSize * 0.5
        cornerRadius = min(14, max(7, min(half.x, half.y) * 0.11))
        let anchorLength = hypot(origin.x, origin.y)
        direction = anchorLength > 0.5 ? origin / anchorLength : SIMD2(-0.8, 0.6)
        let t = age / Float(DesktopWindowHaloMotion.introDuration)
        sweep = animate ? DesktopWindowHaloMotion.ease(t / 0.82) : 1
        gather = animate ? DesktopWindowHaloMotion.ease((t - 0.28) / 0.72) : 1
        let entry = Self.perimeterPosition(angle: atan2(direction.y, direction.x), half: half, radius: cornerRadius)
        phase = animate ? entry + age * 0.40 : 0.19
        self.visibility = visibility * (animate ? DesktopWindowHaloMotion.ease(t / 0.18) : 1)
        self.pulseAge = pulseAge
        self.pulseStrength = animate ? pulseStrength : 0
        pulsePosition = self.pulseStrength > 0
            ? Self.perimeterPosition(angle: pulseAngle, half: half, radius: cornerRadius)
            : 0
        self.intensity = intensity
        self.sweepStyle = sweepStyle.rawValue
    }

    /// Project the click direction onto the perimeter, measured in arc length rather than polar angle.
    private static func perimeterPosition(angle: Float, half: SIMD2<Float>, radius: Float) -> Float {
        let direction = SIMD2(cos(angle), sin(angle))
        let point = direction * half / max(abs(direction.x), abs(direction.y))
        let straight = half - radius
        let q = SIMD2(abs(point.x), abs(point.y)) - straight
        let arc = Float.pi * 0.5 * radius
        let quarter = straight.x + straight.y + arc
        var distance: Float
        if q.x > 0 && q.y > 0 {
            distance = straight.y + radius * atan2(q.y, q.x)
        } else if q.x > q.y {
            distance = abs(point.y)
        } else {
            distance = quarter - abs(point.x)
        }
        if point.x < 0 { distance = 2 * quarter - distance }
        if point.y < 0 { distance = 4 * quarter - distance }
        return distance / (4 * quarter)
    }
}

/// A single translucent light sweep that narrows into a gradient traveling around the window edge.
private final class WindowHaloMetalPipeline: @unchecked Sendable {
    static let shared = WindowHaloMetalPipeline()

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let livePipeline: MTLRenderPipelineState?
    let offscreenPipeline: MTLRenderPipelineState?

    private init() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = try? dev.makeLibrary(source: Self.shaderSource, options: nil),
              let vfn = library.makeFunction(name: "windowHaloVertex"),
              let ffn = library.makeFunction(name: "windowHaloFragment") else {
            device = nil
            commandQueue = nil
            livePipeline = nil
            offscreenPipeline = nil
            return
        }
        device = dev
        commandQueue = queue

        func buildPipeline(format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vfn
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = format
            return try? dev.makeRenderPipelineState(descriptor: desc)
        }

        livePipeline = buildPipeline(format: .bgra8Unorm)
        offscreenPipeline = buildPipeline(format: .rgba8Unorm)
    }

    static func encode(_ uniforms: WindowHaloUniforms, using pipeline: MTLRenderPipelineState,
                       into encoder: MTLRenderCommandEncoder) {
        var uniforms = uniforms
        let length = MemoryLayout<WindowHaloUniforms>.stride
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: length, index: 0)
        encoder.setFragmentBytes(&uniforms, length: length, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                               instanceCount: uniforms.perimeterOnly ? 4 : 1)
    }

    private static let shaderSource = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 panelSize;
        float2 windowSize;
        float2 direction;
        float cornerRadius;
        float sweep;
        float gather;
        float phase;
        float visibility;
        float pulseAge;
        float pulsePosition;
        float pulseStrength;
        float intensity;
        uint sweepStyle;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 point;
    };

    vertex VertexOut windowHaloVertex(uint vertexID [[vertex_id]], uint side [[instance_id]],
                                      constant Uniforms& u [[buffer(0)]]) {
        const float2 vertices[6] = {
            float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
            float2(0.0, 1.0), float2(1.0, 0.0), float2(1.0, 1.0)
        };
        float2 halfSize = u.windowSize * 0.5;
        float2 outer = halfSize + 8.0;
        float2 a = -outer;
        float2 b = outer;
        if (u.gather >= 1.0) {
            // Once the light has reached the rim, submit only four disjoint edge
            // strips rather than shading the full window and testing each pixel.
            float2 inner = max(halfSize - u.cornerRadius - 7.0, 0.0);
            switch (side) {
                case 0: a.y = inner.y; break;
                case 1: b.y = -inner.y; break;
                case 2: a.y = -inner.y; b.y = inner.y; b.x = -inner.x; break;
                default: a.y = -inner.y; b.y = inner.y; a.x = inner.x; break;
            }
        }
        float2 point = mix(a, b, vertices[vertexID]);
        VertexOut out;
        out.position = float4(point * (2.0 / u.panelSize), 0.0, 1.0);
        out.point = point;
        return out;
    }

    static inline float4 over(float4 below, float luminance, float alpha) {
        return float4(float3(229.0, 154.0, 121.0) / 255.0 * (luminance * alpha), alpha) + below * (1.0 - alpha);
    }

    static inline float roundedDistance(float2 p, float2 halfSize, float radius) {
        float2 q = abs(p) - halfSize + radius;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    }

    static inline float softBand(float distance, float width) {
        float x = abs(distance) / width;
        float falloff = max(0.0, 1.0 - x * x);
        return falloff * falloff * falloff;
    }

    static inline float loopDistance(float a, float b) {
        return abs(fract(a - b + 0.5) - 0.5);
    }

    static inline float perimeterPosition(float2 p, float2 halfSize, float radius) {
        float2 straight = halfSize - radius;
        float2 q = abs(p) - straight;
        float quarter = straight.x + straight.y + 1.570796327 * radius;
        float distance;
        if (q.x > 0.0 && q.y > 0.0) {
            distance = straight.y + radius * atan2(q.y, q.x);
        } else if (q.x > q.y) {
            distance = min(abs(p.y), straight.y);
        } else {
            distance = quarter - min(abs(p.x), straight.x);
        }
        if (p.x < 0.0) distance = 2.0 * quarter - distance;
        if (p.y < 0.0) distance = 4.0 * quarter - distance;
        return distance / (4.0 * quarter);
    }

    fragment float4 windowHaloFragment(VertexOut in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
        const float exteriorReach = 7.0;
        const float interiorReach = 6.0;
        float2 halfSize = u.windowSize * 0.5;
        float edge = roundedDistance(in.point, halfSize, u.cornerRadius);
        bool perimeterOnly = u.gather >= 1.0;
        if (u.visibility <= 0.002 || edge > exteriorReach || (perimeterOnly && edge < -interiorReach)) {
            return float4(0.0);
        }

        float distance = edge + 0.16;
        float width = 0.82;
        float sweepLight = 0.0;
        float windowMask = 1.0;
        float definition = smoothstep(0.42, 0.985, u.gather);

        if (!perimeterOnly) {
            float2 normalized = in.point / halfSize;
            float2 tangent = float2(-u.direction.y, u.direction.x);
            float2 local = float2(dot(normalized, u.direction), dot(normalized, tangent));
            float minHalf = min(halfSize.x, halfSize.y);
            float broadWidth = clamp(minHalf * 0.25, 10.0, 72.0);
            float sweepDistance = distance;
            float widthBias = 1.0;

            if (u.sweepStyle == 1u) {
                // Style 1: Diagonal glass curtain — a gently bowed amber light band gliding along the entry axis.
                float bow = 0.16 * local.y * local.y;
                float travel = mix(-1.28, 1.24, u.sweep);
                sweepDistance = (local.x - travel + bow) * minHalf * 0.88;
                sweepLight = 0.24 + 0.76 * (1.0 - smoothstep(0.15, 1.35, abs(local.y)));
                widthBias = 0.82 + 0.22 * (1.0 - smoothstep(0.0, 1.15, abs(local.y)));
            } else if (u.sweepStyle == 2u) {
                // Style 2: Radial bloom — a calm concentric oval wave expanding outward from an orb-biased center.
                float2 centerShift = u.direction * (0.20 * (1.0 - u.gather));
                float2 oval = (normalized - centerShift) * float2(0.86, 0.86);
                float radius = mix(0.12, 1.08, u.sweep);
                sweepDistance = (length(oval) - radius) * minHalf;
                float directional = smoothstep(-0.65, 0.90, dot(normalize(oval + float2(1e-4, 0.0)), u.direction));
                sweepLight = 0.46 + 0.54 * directional;
                widthBias = 0.88;
            } else if (u.sweepStyle == 3u) {
                // Style 3: Vertical wash — a silky top-to-bottom (or bottom-to-top) meniscus light veil.
                float signY = (u.direction.y >= 0.0) ? 1.0 : -1.0;
                float curve = 0.14 * normalized.x * normalized.x;
                float scan = mix(1.18, -1.16, u.sweep) * signY;
                sweepDistance = ((normalized.y - scan) * signY + curve) * halfSize.y * 0.86;
                sweepLight = 0.30 + 0.70 * (1.0 - smoothstep(0.25, 1.25, abs(normalized.x)));
                widthBias = 0.86 + 0.18 * (1.0 - smoothstep(0.0, 1.1, abs(normalized.x)));
            } else if (u.sweepStyle == 4u) {
                // Style 4: Dual converge — two gentle symmetric bands gliding from opposite edges and merging onto the rim.
                float front = mix(0.06, 1.04, u.sweep);
                float waveA = (abs(local.x) - front + 0.12 * local.y * local.y) * minHalf * 0.92;
                float waveB = (abs(local.y) - mix(0.24, 1.06, u.sweep) + 0.10 * local.x * local.x) * minHalf * 0.96;
                sweepDistance = min(waveA, waveB);
                sweepLight = 0.36 + 0.64 * smoothstep(0.0, 1.1, max(abs(local.x), abs(local.y)));
                widthBias = 0.76;
            } else {
                // Style 0: Classic orbital arc — an off-center elongated arc sweeping across and tightening onto the rim.
                float skew = local.y * local.y;
                local.x += (1.0 - u.gather) * (mix(0.48, 0.15, u.sweep) - 0.20 * skew);
                float2 ellipse = local * float2(0.96, 0.75);
                sweepDistance = (length(ellipse) - mix(0.56, 1.0, u.sweep)) * minHalf;
                float directionLight = smoothstep(-0.34, 0.88, ellipse.x / max(0.065, length(ellipse)));
                sweepLight = 0.16 + 0.84 * directionLight;
                widthBias = 0.73 + 0.27 * (1.0 - smoothstep(0.12, 1.2, abs(local.y)));
            }

            distance = mix(sweepDistance, distance, u.gather);
            width = mix(broadWidth * widthBias, width, smoothstep(0.0, 1.0, u.gather));
            windowMask = mix(1.0 - smoothstep(-1.0, 3.0, edge), 1.0, definition);
        }

        float flow = 0.0;
        float tap = 0.0;
        if (definition > 0.001) {
            float location = perimeterPosition(in.point, halfSize, u.cornerRadius);
            float leading = softBand(loopDistance(location, u.phase), 0.19);
            float following = softBand(loopDistance(location, u.phase - 0.28), 0.40);
            flow = saturate(0.96 * leading + 0.33 * following);
            if (u.pulseStrength > 0.001 && u.pulseAge < 1.0) {
                float radius = 0.34 * u.pulseAge;
                float wave = softBand(loopDistance(location, u.pulsePosition) - radius, 0.035 + 0.08 * u.pulseAge);
                float decay = smoothstep(0.0, 0.12, u.pulseAge) * (1.0 - smoothstep(0.42, 1.0, u.pulseAge));
                tap = wave * decay * u.pulseStrength;
            }
        }

        float broadLight = 0.15 * sweepLight;
        float fineLight = min(0.64, 0.20 + 0.36 * flow + 0.16 * tap);
        float core = mix(broadLight, fineLight, definition) * softBand(distance, width);
        float ambientWidth = mix(width * 1.80, 3.55, definition);
        float ambientAlpha = mix(0.046 * sweepLight, 0.024 + 0.065 * flow + 0.042 * tap, definition);
        float glow = ambientAlpha * softBand(distance + mix(width * 0.16, -0.32, definition), ambientWidth);

        // A little contrast on the luminescent thread keeps it legible against a white window.
        float shade = definition * (0.045 + 0.035 * flow) * softBand(edge + 0.90, 1.20);
        float4 color = over(float4(0.0), 0.35, shade);
        color = over(color, 0.93, glow * windowMask);
        color = over(color, 1.0, core * windowMask);
        return color * u.visibility * mix(0.65, 1.0, saturate(u.intensity));
    }
    """#
}

/// A sweep of clay light that gathers into a fine, flowing outline around an external window.
@MainActor final class DesktopWindowFeedback: NSObject {
    override init() {
        super.init()
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(suspendFeedback(_:)),
                                                               name: name, object: nil)
        }
    }

    @objc private func suspendFeedback(_ notification: Notification) {
        clear(immediate: true)
    }

    static let panelIdentifier = NSUserInterfaceItemIdentifier("PlaudeDesktopWindowFeedback")
    static let outerBleed: CGFloat = 34

    static var visibleWindowID: Int? {
        NSApp?.windows.first { $0.identifier == panelIdentifier && $0.isVisible }?.windowNumber
    }
    static func isOverlayWindow(_ number: Int) -> Bool { visibleWindowID == number }

    /// Piri's floating orb center in AppKit screen coordinates, used to orient the sweep.
    var orbScreenPoint: () -> CGPoint? = { nil }
    /// Optional hook checking whether window halos are enabled in settings.
    var isEnabled: () -> Bool = { true }
    /// Optional hook for halo glow intensity (`orbGlowEnabled`).
    var glowIntensity: () -> Float = { 1.0 }

    private struct Target {
        let application: NSRunningApplication
        let windowID: Int
        let owner: UUID
    }

    private struct PendingShow {
        let id: UUID
        let owner: UUID
        let task: Task<Void, Never>
    }

    private var target: Target?
    private var panel: DesktopWindowFeedbackPanel?
    private var timer: Timer?
    private var pendingShow: PendingShow?
    private var lastWindowFrame: CGRect?

    func show(pid: pid_t, windowID: Int, owner: UUID,
              originScreenPoint: CGPoint? = nil) {
        guard isEnabled() else {
            clear(immediate: true)
            return
        }
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier, windowID > 0,
              let application = NSRunningApplication(processIdentifier: pid), !application.isTerminated else {
            clear(owner: owner)
            return
        }
        let nextTarget = Target(application: application, windowID: windowID, owner: owner)
        guard let geometry = currentGeometry(for: nextTarget) else {
            clear(owner: owner)
            return
        }
        let sameWindow = target?.windowID == windowID && target?.application.processIdentifier == pid
        cancelPendingShow()
        target = nextTarget
        lastWindowFrame = geometry.windowFrame

        let overlay = panel ?? DesktopWindowFeedbackPanel(contentRect: geometry.panelFrame)
        panel = overlay
        overlay.haloView.onDissolved = { [weak self] in
            self?.handleOverlayDissolved()
        }
        overlay.haloView.intensity = glowIntensity()

        let origin = originScreenPoint ?? orbScreenPoint()
        overlay.haloView.activate(windowFrame: geometry.windowFrame, sameWindow: sameWindow,
                                  originScreenPoint: origin)
        present(overlay, at: geometry)
        startTrackingTimer()
    }

    /// Resolves an application's primary on-screen window and displays the light sweep.
    /// When `waitForWindow` is true (e.g., right after launching an app), retries briefly until the window mounts.
    func showApplication(_ application: NSRunningApplication, owner: UUID,
                         waitForWindow: Bool = false, valid: (@MainActor () -> Bool)? = nil) {
        guard isEnabled(), valid?() ?? true, !application.isTerminated,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let pid = application.processIdentifier
        if let windowID = Self.primaryWindowID(for: pid) {
            show(pid: pid, windowID: windowID, owner: owner)
            return
        }
        guard waitForWindow else { return }
        cancelPendingShow()
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            defer {
                if self?.pendingShow?.id == id { self?.pendingShow = nil }
            }
            for _ in 0..<14 {
                try? await Task.sleep(for: .milliseconds(45))
                guard let self, !Task.isCancelled, self.isEnabled(),
                      !application.isTerminated, valid?() ?? true else { return }
                if let windowID = Self.primaryWindowID(for: pid) {
                    self.show(pid: pid, windowID: windowID, owner: owner)
                    return
                }
            }
        }
        pendingShow = PendingShow(id: id, owner: owner, task: task)
    }

    /// Adds a short highlight at the perimeter when Piri acts on the window.
    func pulseAction(atQuartzPoint point: CGPoint? = nil, strength: Float = 1.0) {
        guard let panel, panel.isVisible, let windowFrame = lastWindowFrame else { return }
        let angle: Float
        if let point, let primary = NSScreen.screens.first?.frame {
            let appKitPoint = CGPoint(x: primary.minX + point.x, y: primary.maxY - point.y)
            let dx = Float(appKitPoint.x - windowFrame.midX) / max(1, Float(windowFrame.width * 0.5))
            let dy = Float(appKitPoint.y - windowFrame.midY) / max(1, Float(windowFrame.height * 0.5))
            angle = atan2(dy, dx)
        } else {
            angle = Float.random(in: -Float.pi...Float.pi)
        }
        panel.haloView.pulseAction(angle: angle, strength: strength)
    }

    /// Lets the narrow border remain visible for a beat when an operation finishes quickly.
    func finish(owner: UUID) {
        cancelPendingShow(owner: owner)
        guard target?.owner == owner else { return }
        panel?.haloView.finishGracefully()
    }

    func clear(owner: UUID? = nil, immediate: Bool = false) {
        cancelPendingShow(owner: owner)
        guard owner == nil || target?.owner == owner else { return }
        if !immediate, let panel, panel.isVisible {
            panel.haloView.beginDissolve()
        } else {
            panel?.haloView.stopImmediately()
            handleOverlayDissolved()
        }
    }

    private func cancelPendingShow(owner: UUID? = nil) {
        guard let pendingShow, owner == nil || pendingShow.owner == owner else { return }
        pendingShow.task.cancel()
        self.pendingShow = nil
    }

    private func handleOverlayDissolved() {
        target = nil
        lastWindowFrame = nil
        stopTrackingTimer()
        panel?.orderOut(nil)
    }

    private func startTrackingTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.033, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopTrackingTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        guard let panel, let target else {
            stopTrackingTimer()
            return
        }
        guard isEnabled(), let geometry = currentGeometry(for: target) else {
            // The window has left the screen. Remove its overlay in the same update.
            clear(owner: target.owner, immediate: true)
            return
        }
        let moved = lastWindowFrame != geometry.windowFrame
        lastWindowFrame = geometry.windowFrame
        panel.haloView.refreshMotionPreference()
        let intensity = glowIntensity()
        if panel.haloView.intensity != intensity { panel.haloView.intensity = intensity }
        if moved { present(panel, at: geometry) }
    }

    private func present(_ panel: DesktopWindowFeedbackPanel, at geometry: WindowGeometry) {
        if panel.frame != geometry.panelFrame {
            panel.setFrame(geometry.panelFrame, display: false)
        }
        panel.haloView.updateGeometry(windowSize: geometry.windowFrame.size,
                                      panelSize: geometry.panelFrame.size)
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private struct WindowGeometry {
        let windowFrame: CGRect
        let panelFrame: CGRect
    }

    private func currentGeometry(for target: Target) -> WindowGeometry? {
        guard !target.application.isTerminated,
              let primary = NSScreen.screens.first?.frame,
              let number = CGWindowID(exactly: target.windowID),
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
              let row = windows.first(where: {
                  $0[kCGWindowNumber as String] as? Int == target.windowID
                      && $0[kCGWindowOwnerPID as String] as? Int == Int(target.application.processIdentifier)
                      && $0[kCGWindowIsOnscreen as String] as? Bool == true
                      && $0[kCGWindowLayer as String] as? Int == 0
                      && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0
              }),
              let dictionary = row[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: dictionary),
              let windowFrame = Self.appKitWindowFrame(quartzBounds: bounds, primaryScreen: primary),
              NSScreen.screens.contains(where: { $0.frame.intersects(windowFrame) }) else { return nil }
        let panelFrame = windowFrame.insetBy(dx: -Self.outerBleed, dy: -Self.outerBleed)
        return WindowGeometry(windowFrame: windowFrame, panelFrame: panelFrame)
    }

    /// Finds the frontmost normal visible window for a running process.
    static func primaryWindowID(for pid: pid_t) -> Int? {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        for row in windows {
            guard row[kCGWindowOwnerPID as String] as? Int == Int(pid),
                  row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let number = row[kCGWindowNumber as String] as? Int, number > 0,
                  let dict = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  bounds.width > 60, bounds.height > 60 else { continue }
            return number
        }
        return nil
    }

    static func appKitWindowFrame(quartzBounds bounds: CGRect, primaryScreen primary: CGRect) -> CGRect? {
        guard [bounds.minX, bounds.maxY, bounds.width, bounds.height, primary.minX, primary.maxY].allSatisfy(\.isFinite),
              bounds.width > 24, bounds.height > 24, !primary.isEmpty else { return nil }
        return CGRect(x: primary.minX + bounds.minX, y: primary.maxY - bounds.maxY,
                      width: bounds.width, height: bounds.height)
    }

    static func appKitFrame(quartzBounds bounds: CGRect, primaryScreen primary: CGRect) -> CGRect? {
        appKitWindowFrame(quartzBounds: bounds, primaryScreen: primary)?
            .insetBy(dx: -outerBleed, dy: -outerBleed)
    }

    /// Projects Piri's floating orb into a local offset for the sweep direction.
    static func orbEntryOrigin(windowFrame: CGRect, originScreenPoint: CGPoint?) -> SIMD2<Float> {
        let halfW = max(12, Float(windowFrame.width * 0.5))
        let halfH = max(12, Float(windowFrame.height * 0.5))
        let maxOffset = min(halfW, halfH) * 0.30
        guard let origin = originScreenPoint,
              origin.x.isFinite, origin.y.isFinite else {
            return SIMD2(min(halfW * 0.24, maxOffset), min(halfH * 0.18, maxOffset))
        }
        let dx = Float(origin.x - windowFrame.midX)
        let dy = Float(origin.y - windowFrame.midY)
        let length = hypot(dx, dy)
        guard length > 1 else { return .zero }
        let pull = min(maxOffset, length * 0.35)
        return SIMD2(dx / length * pull, dy / length * pull)
    }

    /// Offscreen Metal rasterizer for pixel-verified self-tests and visual keyframe inspection.
    static func renderDiagnosticImage(
        windowSize: CGSize = CGSize(width: 440, height: 300),
        age: Float,
        visibility: Float = 1.0,
        motion: Float = 1.0,
        pulseAge: Float = 1.2,
        pulseAngle: Float = 0.65,
        pulseStrength: Float = 0,
        sweepStyle: DesktopWindowSweepStyle = .orbitalArc,
        scale: CGFloat = 2
    ) -> NSImage? {
        let pipe = WindowHaloMetalPipeline.shared
        guard let dev = pipe.device,
              let queue = pipe.commandQueue,
              let pipeline = pipe.offscreenPipeline else { return nil }

        let panelSize = CGSize(width: windowSize.width + outerBleed * 2,
                               height: windowSize.height + outerBleed * 2)
        let pxW = max(1, Int((panelSize.width * scale).rounded()))
        let pxH = max(1, Int((panelSize.height * scale).rounded()))

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: pxW, height: pxH, mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .shared
        guard let texture = dev.makeTexture(descriptor: desc),
              let cmd = queue.makeCommandBuffer() else { return nil }

        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = texture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].storeAction = .store
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return nil }
        let uniforms = WindowHaloUniforms(panelSize: panelSize, windowSize: windowSize, origin: SIMD2(-0.8, 0.6),
                                          age: age, animate: motion > 0, visibility: visibility, pulseAge: pulseAge,
                                          pulseAngle: pulseAngle, pulseStrength: pulseStrength, intensity: 1,
                                          sweepStyle: sweepStyle)
        WindowHaloMetalPipeline.encode(uniforms, using: pipeline, into: enc)
        enc.endEncoding()

        cmd.commit()
        cmd.waitUntilCompleted()
        guard cmd.status == .completed else { return nil }

        let rowBytes = pxW * 4
        var raw = [UInt8](repeating: 0, count: rowBytes * pxH)
        texture.getBytes(&raw, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, pxW, pxH), mipmapLevel: 0)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let provider = CGDataProvider(data: Data(raw) as CFData),
              let cgImage = CGImage(
                width: pxW, height: pxH,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }
        return NSImage(cgImage: cgImage, size: panelSize)
    }

    deinit {
        let orphan = panel
        DispatchQueue.main.async { orphan?.orderOut(nil) }
        timer?.invalidate()
        pendingShow?.task.cancel()
    }
}

/// Borderless, click-through, screenshot-invisible overlay positioned just below Piri's floating HUD
/// (so Piri's orb & reply card always remain crisp above any desktop window halo).
private final class DesktopWindowFeedbackPanel: NSPanel {
    let haloView = DesktopWindowHaloView()

    init(contentRect: CGRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        identifier = DesktopWindowFeedback.panelIdentifier
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        sharingType = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // One notch below `.floating` (Piri's HUD panel) yet well above all normal desktop windows.
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = haloView
        setAccessibilityElement(false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class DesktopWindowHaloView: NSView {
    var onDissolved: (() -> Void)?
    var intensity: Float = 1.0 {
        didSet { metalView?.intensity = intensity }
    }

    private let metalView: DesktopWindowHaloMetalView?
    private let fallbackStroke: CAShapeLayer?
    private var fallbackDismissTask: Task<Void, Never>?

    init() {
        if WindowHaloMetalPipeline.shared.livePipeline != nil {
            let mtk = DesktopWindowHaloMetalView()
            metalView = mtk
            fallbackStroke = nil
            super.init(frame: .zero)
            wantsLayer = true
            layer?.isOpaque = false
            layer?.backgroundColor = NSColor.clear.cgColor
            mtk.autoresizingMask = [.width, .height]
            addSubview(mtk)
            mtk.onDissolved = { [weak self] in self?.onDissolved?() }
        } else {
            metalView = nil
            let stroke = CAShapeLayer()
            fallbackStroke = stroke
            super.init(frame: .zero)
            wantsLayer = true
            stroke.fillColor = NSColor.clear.cgColor
            stroke.lineWidth = 0.75
            stroke.strokeColor = NSColor(srgbRed: 229/255, green: 154/255, blue: 121/255, alpha: 0.44).cgColor
            stroke.opacity = 0
            layer?.addSublayer(stroke)
        }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        metalView?.frame = bounds
        if let stroke = fallbackStroke {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stroke.frame = bounds
            let inset = DesktopWindowFeedback.outerBleed
            stroke.path = CGPath(roundedRect: bounds.insetBy(dx: inset, dy: inset),
                                 cornerWidth: 13, cornerHeight: 13, transform: nil)
            CATransaction.commit()
        }
    }

    func updateGeometry(windowSize: CGSize, panelSize: CGSize) {
        metalView?.updateGeometry(windowSize: windowSize, panelSize: panelSize)
    }

    func activate(windowFrame: CGRect, sameWindow: Bool, originScreenPoint: CGPoint?) {
        fallbackDismissTask?.cancel()
        fallbackDismissTask = nil
        if let metalView {
            metalView.activate(windowFrame: windowFrame, sameWindow: sameWindow,
                               originScreenPoint: originScreenPoint)
        } else if let stroke = fallbackStroke {
            fade(stroke, to: 1, duration: 0.16)
        }
    }

    func refreshMotionPreference() { metalView?.refreshMotionPreference() }

    func pulseAction(angle: Float, strength: Float) {
        metalView?.pulseAction(angle: angle, strength: strength)
    }

    func finishGracefully() {
        if let metalView {
            metalView.finishGracefully()
        } else {
            beginDissolve()
        }
    }

    func beginDissolve() {
        if let metalView {
            metalView.beginDissolve()
        } else {
            if let stroke = fallbackStroke { fade(stroke, to: 0, duration: 0.22) }
            fallbackDismissTask?.cancel()
            fallbackDismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                guard let self, !Task.isCancelled else { return }
                self.onDissolved?()
            }
        }
    }

    func stopImmediately() {
        fallbackDismissTask?.cancel()
        fallbackDismissTask = nil
        metalView?.stopImmediately()
        if let stroke = fallbackStroke {
            stroke.removeAnimation(forKey: "visibility")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stroke.opacity = 0
            CATransaction.commit()
        }
    }

    private func fade(_ stroke: CAShapeLayer, to opacity: Float, duration: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = stroke.presentation()?.opacity ?? stroke.opacity
        fade.toValue = opacity
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stroke.opacity = opacity
        stroke.add(fade, forKey: "visibility")
        CATransaction.commit()
    }
}

@MainActor
private final class DesktopWindowHaloMetalView: MTKView, MTKViewDelegate {
    var onDissolved: (() -> Void)?
    var intensity: Float = 1.0 {
        didSet {
            if intensity != oldValue, isPaused, motion.state != .hidden { needsDisplay = true }
        }
    }

    private var motion = DesktopWindowHaloMotion()
    private var windowSize: CGSize = .zero
    private var panelSize: CGSize = .zero
    private var orbOrigin: SIMD2<Float> = .zero
    private var sweepStyle: DesktopWindowSweepStyle = .orbitalArc
    private var lastSweepStyle: DesktopWindowSweepStyle?
    private var presentationID = 0

    func refreshMotionPreference() {
        if !limitsAnimation, isPaused, motion.state != .hidden { resumeRendering() }
    }

    private var limitsAnimation: Bool {
        UserDefaults.standard.string(forKey: "motion") == "reduced"
            || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    init() {
        super.init(frame: .zero, device: WindowHaloMetalPipeline.shared.device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        framebufferOnly = true
        preferredFramesPerSecond = 60
        enableSetNeedsDisplay = true
        isPaused = true
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let scale = window?.backingScaleFactor {
            layer?.contentsScale = scale
        }
    }

    func updateGeometry(windowSize: CGSize, panelSize: CGSize) {
        let changed = self.windowSize != windowSize || self.panelSize != panelSize
        self.windowSize = windowSize
        self.panelSize = panelSize
        if changed && isPaused && motion.state != .hidden {
            needsDisplay = true
        }
    }

    func activate(windowFrame: CGRect, sameWindow: Bool, originScreenPoint: CGPoint?) {
        presentationID &+= 1
        windowSize = windowFrame.size
        panelSize = windowFrame.insetBy(dx: -DesktopWindowFeedback.outerBleed,
                                        dy: -DesktopWindowFeedback.outerBleed).size
        if !sameWindow || motion.state == .hidden {
            orbOrigin = DesktopWindowFeedback.orbEntryOrigin(windowFrame: windowFrame,
                                                             originScreenPoint: originScreenPoint)
            let chosen = DesktopWindowSweepStyle.random(excluding: lastSweepStyle)
            sweepStyle = chosen
            lastSweepStyle = chosen
        }
        motion.activate(at: CACurrentMediaTime(), sameWindow: sameWindow, reduceMotion: limitsAnimation)
        resumeRendering()
    }

    func pulseAction(angle: Float, strength: Float) {
        guard !limitsAnimation else { return }
        motion.triggerPulse(angle: angle, strength: strength, at: CACurrentMediaTime())
        resumeRendering()
    }

    func finishGracefully() {
        motion.finishGracefully(at: CACurrentMediaTime(),
                                reduceMotion: limitsAnimation)
        resumeRendering()
    }

    func beginDissolve() {
        motion.beginDissolve(at: CACurrentMediaTime(),
                             reduceMotion: limitsAnimation)
        resumeRendering()
    }

    func stopImmediately() {
        presentationID &+= 1
        motion.reset()
        pauseRendering()
    }

    private func resumeRendering() {
        if isPaused {
            isPaused = false
            enableSetNeedsDisplay = false
        }
    }

    private func pauseRendering() {
        if !isPaused {
            isPaused = true
            enableSetNeedsDisplay = true
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if isPaused && motion.state != .hidden {
            needsDisplay = true
        }
    }

    func draw(in view: MTKView) {
        let limited = limitsAnimation
        let sample = motion.advance(at: CACurrentMediaTime(), reduceMotion: limited)
        let effPanel = panelSize.width > 1 && panelSize.height > 1 ? panelSize : bounds.size
        let effWin = windowSize.width > 1 && windowSize.height > 1
            ? windowSize
            : CGSize(width: max(24, effPanel.width - DesktopWindowFeedback.outerBleed * 2),
                     height: max(24, effPanel.height - DesktopWindowFeedback.outerBleed * 2))
        if !sample.isVisible {
            pauseRendering()
            let completedID = presentationID
            DispatchQueue.main.async { [weak self] in
                guard let self, self.presentationID == completedID, self.motion.state == .hidden else { return }
                self.onDissolved?()
            }
        }

        let pipe = WindowHaloMetalPipeline.shared
        guard let pipeline = pipe.livePipeline,
              let queue = pipe.commandQueue,
              let drawable = currentDrawable,
              let rpd = currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
        let uniforms = WindowHaloUniforms(panelSize: effPanel, windowSize: effWin, origin: orbOrigin,
                                          age: sample.age, animate: !limited, visibility: sample.visibility,
                                          pulseAge: sample.pulseAge, pulseAngle: sample.pulseAngle,
                                          pulseStrength: sample.pulseStrength, intensity: intensity,
                                          sweepStyle: sweepStyle)
        WindowHaloMetalPipeline.encode(uniforms, using: pipeline, into: enc)
        enc.endEncoding()

        cmd.present(drawable)
        cmd.commit()

        if !sample.needsFrames { pauseRendering() }
    }
}
