// Window-recognition feedback shares the same restrained edge treatment as Cuet.
import AppKit
import Metal
import MetalKit
import QuartzCore

/// One brief paper sweep, a static edge, and a reversible fade.
struct DesktopWindowHaloMotion: Equatable, Sendable {
    static let introDuration: TimeInterval = 0.54
    static let minimumFinishHold: TimeInterval = 0.54
    static let postSettleLinger: TimeInterval = 0.12
    static let dissolveDuration: TimeInterval = 0.22
    static let pulseDuration: TimeInterval = 0.30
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
            let fadeIn = reduceMotion ? Self.reducedFadeInDuration : 0.19
            let fade = Self.ease(age / Float(fadeIn))
            let restore = recovery.map { saved in
                Self.mix(saved.visibility, 1, Self.ease(Float((now - saved.startedAt) / Self.recoveryDuration)))
            } ?? 1
            return visibleSample(age: age, visibility: fade * restore,
                                 animating: fade < 1 || restore < 1 || finishAt != nil || (!reduceMotion && age < Float(Self.introDuration)))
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

private struct WindowHaloUniforms {
    var panelSize: SIMD2<Float>
    var windowSize: SIMD2<Float>
    var direction: SIMD2<Float>
    var cornerRadius: Float
    var arrival: Float
    var visibility: Float
    var pulseAge: Float
    var pulsePosition: Float
    var pulseStrength: Float
    var intensity: Float


    init(panelSize: CGSize, windowSize: CGSize, origin: SIMD2<Float>, age: Float, animate: Bool,
         visibility: Float, pulseAge: Float, pulseAngle: Float, pulseStrength: Float, intensity: Float) {
        self.panelSize = SIMD2(Float(panelSize.width), Float(panelSize.height))
        self.windowSize = SIMD2(Float(windowSize.width), Float(windowSize.height))
        let half = self.windowSize * 0.5
        cornerRadius = min(14, max(7, min(half.x, half.y) * 0.11))
        let anchorLength = hypot(origin.x, origin.y)
        direction = anchorLength > 0.5 ? origin / anchorLength : SIMD2(-0.8, 0.6)
        let progress = min(1, max(0, age / Float(DesktopWindowHaloMotion.introDuration)))
        let travel = DesktopWindowHaloMotion.ease(progress)
        arrival = animate ? 1 - travel : 0
        self.visibility = visibility
        self.pulseAge = pulseAge
        self.pulseStrength = animate ? pulseStrength : 0
        pulsePosition = self.pulseStrength > 0
            ? Self.perimeterPosition(angle: pulseAngle, half: half, radius: cornerRadius)
            : 0
        self.intensity = intensity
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

/// Draws the brief paper sweep and the stationary edge in the live overlay and diagnostics.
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
                               instanceCount: 4)
    }

    private static let shaderSource = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float2 panelSize;
        float2 windowSize;
        float2 direction;
        float cornerRadius;
        float arrival;
        float visibility;
        float pulseAge;
        float pulsePosition;
        float pulseStrength;
        float intensity;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 point;
    };

    vertex VertexOut windowHaloVertex(uint vertexID [[vertex_id]], uint side [[instance_id]],
                                     constant Uniforms& u [[buffer(0)]]) {
        const float2 vertices[6] = {
            float2(0, 0), float2(1, 0), float2(0, 1), float2(0, 1), float2(1, 0), float2(1, 1)
        };
        float2 halfSize = u.windowSize * 0.5;
        float2 outer = halfSize + 4.0;
        float2 inner = max(halfSize - u.cornerRadius - 3.0, 0.0);
        float2 a = -outer;
        float2 b = outer;
        // The compositor owns the moving reflection. Metal only paints the edge.
        switch (side) {
            case 0: a.y = inner.y; break;
            case 1: b.y = -inner.y; break;
            case 2: a.y = -inner.y; b.y = inner.y; b.x = -inner.x; break;
            default: a.y = -inner.y; b.y = inner.y; a.x = inner.x; break;
        }
        float2 point = mix(a, b, vertices[vertexID]);
        VertexOut out;
        out.position = float4(point * (2.0 / u.panelSize), 0.0, 1.0);
        out.point = point;
        return out;
    }

    static inline float4 over(float4 below, float3 pigment, float opacity) {
        return float4(pigment * opacity, opacity) + below * (1.0 - opacity);
    }

    static inline float roundedDistance(float2 p, float2 halfSize, float radius) {
        float2 q = abs(p) - halfSize + radius;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    }

    static inline float line(float distance, float near, float far) {
        return 1.0 - smoothstep(near, far, abs(distance));
    }

    static inline float perimeterPosition(float2 p, float2 halfSize, float radius) {
        float2 straight = halfSize - radius;
        float2 q = abs(p) - straight;
        float quarter = straight.x + radius * 1.570796327 + straight.y;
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
        float2 halfSize = u.windowSize * 0.5;
        float edge = roundedDistance(in.point, halfSize, u.cornerRadius);
        if (u.visibility <= 0.002 || edge > 3.15) return float4(0);

        float4 paper = float4(0);
        if (edge < -2.65) return paper * u.visibility;

        float2 cornerPoint = abs(in.point) - (halfSize - u.cornerRadius);
        float cornerReach = clamp(min(halfSize.x, halfSize.y) * 0.23, 14.0, 32.0);
        float corner = smoothstep(-cornerReach, -2.0, min(cornerPoint.x, cornerPoint.y));
        float facing = smoothstep(-0.50, 0.88, dot(in.point / halfSize, u.direction));
        float tap = 0.0;
        if (u.pulseStrength > 0.0 && u.pulseAge < 1.0) {
            float p = perimeterPosition(in.point, halfSize, u.cornerRadius);
            float d = abs(fract(p - u.pulsePosition + 0.5) - 0.5);
            float width = min(0.07, 36.0 / (4.0 * (halfSize.x + halfSize.y)));
            float envelope = smoothstep(0.0, 0.16, u.pulseAge) * (1.0 - smoothstep(0.16, 1.0, u.pulseAge));
            tap = line(d, width * 0.20, width) * envelope * u.pulseStrength;
        }

        // Low-contrast pencil edge and short terracotta corner ticks. Keep a tiny opposing
        // neutral edge beneath the pigment so the same treatment reads on white and near-black.
        float accent = clamp(corner * (0.27 + (0.12 + 0.16 * facing) * u.arrival) + 0.31 * tap, 0.0, 0.62);
        float4 ink = over(paper, float3(0.23, 0.20, 0.19),
                          (0.14 + 0.09 * corner) * line(edge + 0.92, 0.20, 1.55));
        ink = over(ink, float3(0.83, 0.79, 0.75),
                   (0.17 + 0.07 * corner) * line(edge - 0.64, 0.18, 1.14));
        ink = over(ink, float3(0.85, 0.46, 0.33),
                   accent * line(edge + 0.19, 0.34, 1.14));
        return ink * u.visibility * mix(0.72, 1.0, saturate(u.intensity));
    }
    """#
}

/// Brief recognition sweep and a quiet stationary edge on the actual operation target.
@MainActor final class DesktopWindowFeedback: NSObject {
    override init() {
        super.init()
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(suspendFeedback(_:)),
                                                               name: name, object: nil)
        }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(foregroundChanged(_:)),
                                                               name: name, object: nil)
        }
    }

    @objc private func foregroundChanged(_ notification: Notification) {
        let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
        let activated = notification.name == NSWorkspace.didActivateApplicationNotification
        if let pendingShow, activated ? pid != pendingShow.pid : pid == pendingShow.pid { cancelPendingShow() }
        guard let target else { return }
        if activated ? pid != target.application.processIdentifier : pid == target.application.processIdentifier {
            clear(owner: target.owner, immediate: true)
        } else if activated { refresh() }
    }

    @objc private func suspendFeedback(_ notification: Notification) {
        clear(immediate: true)
    }

    static let panelIdentifier = NSUserInterfaceItemIdentifier("OregairuDesktopWindowFeedback")
    static let outerBleed: CGFloat = 10

    static var visibleWindowID: Int? {
        NSApp?.windows.first { $0.identifier == panelIdentifier && $0.isVisible }?.windowNumber
    }
    static func isOverlayWindow(_ number: Int) -> Bool { visibleWindowID == number }

    /// Piri's floating orb center in AppKit screen coordinates, used to bias the short edge acknowledgment.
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
        let pid: pid_t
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
            clear(owner: owner, immediate: true)
            return
        }
        let nextTarget = Target(application: application, windowID: windowID, owner: owner)
        guard let geometry = currentGeometry(for: nextTarget) else {
            clear(owner: owner, immediate: true)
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

    /// Resolves an application's primary on-screen window and shows the window edge.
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
        clear(owner: owner, immediate: true)
        guard waitForWindow else { return }
        cancelPendingShow()
        let id = UUID()
        let task = Task { @MainActor [weak self] in
            defer {
                if self?.pendingShow?.id == id { self?.pendingShow = nil }
            }
            for _ in 0..<14 {
                try? await Task.sleep(for: .milliseconds(45))
                guard let self, !Task.isCancelled, self.pendingShow?.id == id, self.isEnabled(),
                      !application.isTerminated, valid?() ?? true else { return }
                if let windowID = Self.primaryWindowID(for: pid) {
                    self.show(pid: pid, windowID: windowID, owner: owner)
                    return
                }
            }
        }
        pendingShow = PendingShow(pid: pid, id: id, owner: owner, task: task)
    }

    /// Adds a short highlight at the perimeter when Piri acts on the window.
    func pulseAction(atQuartzPoint point: CGPoint? = nil, strength: Float = 1.0) {
        refresh()
        guard let panel, panel.isVisible, let windowFrame = lastWindowFrame else { return }
        let angle: Float
        if let point, let primary = NSScreen.screens.first?.frame {
            let appKitPoint = CGPoint(x: primary.minX + point.x, y: primary.maxY - point.y)
            let dx = Float(appKitPoint.x - windowFrame.midX) / max(1, Float(windowFrame.width * 0.5))
            let dy = Float(appKitPoint.y - windowFrame.midY) / max(1, Float(windowFrame.height * 0.5))
            angle = atan2(dy, dx)
        } else {
            angle = 0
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
            handleOverlayDissolved()
        }
    }

    private func cancelPendingShow(owner: UUID? = nil) {
        guard let pendingShow, owner == nil || pendingShow.owner == owner else { return }
        pendingShow.task.cancel()
        self.pendingShow = nil
    }

    private func handleOverlayDissolved() {
        panel?.haloView.stopImmediately()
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
        // AppKit does not reliably order an accessory panel relative to a
        // foreign window number. The foreground/window gate, not ordering
        // against that foreign number, owns the overlay's lifetime.
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private struct WindowGeometry {
        let windowFrame: CGRect
        let panelFrame: CGRect
    }

    private func currentGeometry(for target: Target) -> WindowGeometry? {
        guard !target.application.isTerminated, !target.application.isHidden,
              let primary = NSScreen.screens.first?.frame,
              let front = Self.frontWindow(for: target.application.processIdentifier),
              front.id == target.windowID else { return nil }
        let bounds = front.bounds
        guard let windowFrame = Self.appKitWindowFrame(quartzBounds: bounds, primaryScreen: primary),
              NSScreen.screens.contains(where: { $0.frame.intersects(windowFrame) }) else { return nil }
        let panelFrame = windowFrame.insetBy(dx: -Self.outerBleed, dy: -Self.outerBleed)
        return WindowGeometry(windowFrame: windowFrame, panelFrame: panelFrame)
    }

    static func primaryWindowID(for pid: pid_t) -> Int? { frontWindow(for: pid)?.id }

    private static func frontWindow(for pid: pid_t) -> (id: Int, bounds: CGRect)? {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return nil }
        return frontWindow(in: rows, pid: pid)
    }

    // Rows arrive in WindowServer stacking order. A visible document in the
    // same application is not necessarily the document the user can act on.
    static func frontWindow(in rows: [[String: Any]], pid: pid_t) -> (id: Int, bounds: CGRect)? {
        for row in rows {
            guard row[kCGWindowOwnerPID as String] as? Int == Int(pid),
                  row[kCGWindowIsOnscreen as String] as? Bool != false,
                  row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let number = row[kCGWindowNumber as String] as? Int, number > 0,
                  let dict = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  bounds.width > 24, bounds.height > 24 else { continue }
            return (number, bounds)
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

    /// Projects Piri's floating orb into a local offset for the corner acknowledgment.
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
                                          pulseAngle: pulseAngle, pulseStrength: pulseStrength, intensity: 1)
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
        if motion > 0 && age < Float(DesktopWindowHaloMotion.introDuration) {
            raw.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: pxW, height: pxH,
                    bitsPerComponent: 8, bytesPerRow: rowBytes, space: colorSpace, bitmapInfo: bitmapInfo) else { return }
                let layer = WindowPaperSweep.make()
                layer.frame = CGRect(origin: .zero, size: windowSize).insetBy(dx: 3, dy: 3)
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: outerBleed + 3, y: outerBleed + 3)
                let pose = WindowPaperSweep.pose(age / Float(DesktopWindowHaloMotion.introDuration))
                layer.startPoint = pose.start
                layer.endPoint = pose.end
                layer.opacity = pose.opacity * visibility
                layer.render(in: context)
            }
        }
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
        // Above the observed document, below Cuet's floating controls.
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = haloView
        setAccessibilityElement(false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// A finite compositor animation keeps travelling when AX work or a blocked
// drawable delays the next main-thread frame. Its resting opacity is zero.
@MainActor private enum WindowPaperSweep {
    static func make() -> CAGradientLayer {
        let layer = CAGradientLayer()
        let clay = NSColor(srgbRed: 0.90, green: 0.69, blue: 0.55, alpha: 1)
        layer.colors = [0.0, 0.15, 0.83, 1.0, 0.8, 0.12, 0.0].map { clay.withAlphaComponent($0).cgColor }
        layer.locations = [0, 0.14, 0.44, 0.60, 0.71, 0.92, 1]
        layer.cornerRadius = 11
        layer.masksToBounds = true
        layer.opacity = 0
        return layer
    }

    static func pose(_ progress: Float) -> (start: CGPoint, end: CGPoint, opacity: Float) {
        let center = CGFloat(DesktopWindowHaloMotion.mix(-1.58, 1.62, DesktopWindowHaloMotion.ease(progress)))
        func point(_ d: CGFloat) -> CGPoint { CGPoint(x: 0.5 + d * 0.38, y: 0.5 - d * 0.325) }
        let opacity = 0.088 * DesktopWindowHaloMotion.ease(progress / 0.24)
            * (1 - DesktopWindowHaloMotion.ease((progress - 0.70) / 0.30))
        return (point(center - 0.48), point(center + 0.32), opacity)
    }

    static func play(on layer: CAGradientLayer) {
        let poses = (0...24).map { pose(Float($0) / 24) }
        func track(_ key: String, _ values: [Any]) -> CAKeyframeAnimation {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.duration = DesktopWindowHaloMotion.introDuration
            return animation
        }
        let group = CAAnimationGroup()
        group.animations = [track("startPoint", poses.map { NSValue(point: $0.start) }),
                            track("endPoint", poses.map { NSValue(point: $0.end) }),
                            track("opacity", poses.map { NSNumber(value: $0.opacity) })]
        group.duration = DesktopWindowHaloMotion.introDuration
        layer.add(group, forKey: "paper")
    }
}

@MainActor
private final class DesktopWindowHaloView: NSView {
    private let sweep = WindowPaperSweep.make()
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
            stroke.lineWidth = 0.85
            stroke.strokeColor = NSColor(srgbRed: 217/255, green: 119/255, blue: 87/255, alpha: 0.46).cgColor
            stroke.opacity = 0
            layer?.addSublayer(stroke)
        }
        layer?.addSublayer(sweep)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        metalView?.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let inset = DesktopWindowFeedback.outerBleed + 3
        sweep.frame = bounds.insetBy(dx: inset, dy: inset)
        CATransaction.commit()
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
        if !sameWindow {
            sweep.removeAnimation(forKey: "paper")
            if metalView?.limitsAnimation == false { WindowPaperSweep.play(on: sweep) }
        }
        if let metalView {
            metalView.activate(windowFrame: windowFrame, sameWindow: sameWindow,
                               originScreenPoint: originScreenPoint)
        } else if let stroke = fallbackStroke {
            fade(stroke, to: 1, duration: 0.16)
        }
    }

    func refreshMotionPreference() {
        metalView?.refreshMotionPreference()
        if metalView?.limitsAnimation == true { sweep.removeAnimation(forKey: "paper") }
    }

    func pulseAction(angle: Float, strength: Float) {
        metalView?.pulseAction(angle: angle, strength: strength)
    }

    func finishGracefully() {
        if let metalView {
            metalView.finishGracefully()
            scheduleDismissal(after: DesktopWindowHaloMotion.minimumFinishHold + DesktopWindowHaloMotion.dissolveDuration)
        } else {
            beginDissolve()
        }
    }

    func beginDissolve() {
        sweep.removeAnimation(forKey: "paper")
        metalView?.beginDissolve()
        if let stroke = fallbackStroke { fade(stroke, to: 0, duration: 0.22) }
        scheduleDismissal(after: DesktopWindowHaloMotion.dissolveDuration)
    }

    // Closing a window must not depend on Metal issuing a final draw callback.
    private func scheduleDismissal(after duration: TimeInterval) {
        fallbackDismissTask?.cancel()
        fallbackDismissTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            self?.onDissolved?()
        }
    }

    func stopImmediately() {
        sweep.removeAnimation(forKey: "paper")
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
    private var lastReducedPreference: Bool?
    private var presentationID = 0

    func refreshMotionPreference() {
        let reduced = limitsAnimation
        guard lastReducedPreference != reduced else { return }
        lastReducedPreference = reduced
        if isPaused, motion.state != .hidden { needsDisplay = true }
    }

    var limitsAnimation: Bool {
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
            enableSetNeedsDisplay = false
            isPaused = false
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
                                          pulseStrength: sample.pulseStrength, intensity: intensity)
        WindowHaloMetalPipeline.encode(uniforms, using: pipeline, into: enc)
        enc.endEncoding()

        cmd.present(drawable)
        cmd.commit()

        if !sample.needsFrames { pauseRendering() }
    }
}
