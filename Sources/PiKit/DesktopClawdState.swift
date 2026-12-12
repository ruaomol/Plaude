import Foundation
import CoreGraphics

public enum DesktopClawdPresentation: Equatable {
    case hidden, docked, desktop
    public static func resolve(enabled: Bool, detached: Bool, codeSurfaceAvailable: Bool, appReady: Bool = true) -> Self {
        guard enabled, appReady else { return .hidden }
        // Once explicitly detached, the pet owns its desktop lifetime. Page
        // visibility controls only the in-window Code anchor.
        if detached { return .desktop }
        return codeSurfaceAvailable ? .docked : .hidden
    }
}

/// Logical names match clawd-on-desk's theme manifest. Artwork is never inferred
/// from a filename or substituted with newly drawn poses.
public enum DesktopClawdPhase: String, CaseIterable, Sendable {
    case idle, roam, yawning, dozing, collapsing, sleeping, waking
    case thinking, working, juggling, sweeping, error, attention, notification, carrying
    public var priority: Int {
        switch self {
        case .error: 8
        case .notification: 7
        case .sweeping: 6
        case .attention: 5
        case .carrying, .juggling: 4
        case .working: 3
        case .thinking: 2
        case .idle, .roam: 1
        default: 0
        }
    }
    public var isBusy: Bool { [.thinking, .working, .juggling, .sweeping, .carrying].contains(self) }
    public var isSleep: Bool { [.yawning, .dozing, .collapsing, .sleeping].contains(self) }
}

public struct DesktopClawdActivity: Sendable {
    public var sessionID: String
    public var phase: DesktopClawdPhase
    public var subagents: Int
    public var hint: String?
    public var workKind: ClawdWorkKind?
    public var detail: String?
    public init(sessionID: String, phase: DesktopClawdPhase, subagents: Int = 0, hint: String? = nil, workKind: ClawdWorkKind? = nil, detail: String? = nil) {
        self.sessionID = sessionID; self.phase = phase; self.subagents = subagents; self.hint = hint; self.workKind = workKind; self.detail = detail
    }
    /// Pending decisions lock the pet, even when another conversation has an
    /// error. Background sessions participate on exactly the same terms.
    public static func dominant(_ activities: [Self]) -> Self {
        if let decision = activities.first(where: { $0.phase == .notification }) { return decision }
        return activities.enumerated().max {
            $0.element.phase.priority == $1.element.phase.priority ? $0.offset > $1.offset : $0.element.phase.priority < $1.element.phase.priority
        }?.element ?? .init(sessionID: "", phase: .idle)
    }
}

public struct DesktopClawdTheme {
    public let manifest: JSON
    public init(data: Data) throws { manifest = try JSONDecoder().decode(JSON.self, from: data) }
    public func seconds(_ group: String, _ key: String, fallback: Double) -> Double {
        let value = group.isEmpty ? manifest["timings"][key] : manifest["timings"][group][key]
        return (Double(value.integer ?? 0) / 1000).positive ?? fallback
    }
    public func asset(phase: DesktopClawdPhase, working: Int, subagents: Int, hint: String? = nil, mini: Bool = false) -> String {
        if mini {
            let state: String = switch phase {
            case .notification, .error: "mini-alert"
            case .attention: "mini-happy"
            case .yawning, .dozing, .collapsing, .sleeping: "mini-sleep"
            default: phase.isBusy ? "mini-working" : "mini-idle"
            }
            return manifest["miniMode"]["states"][state].array.first?.string ?? "clawd-mini-idle.svg"
        }
        if let hint, !manifest["displayHintMap"][hint].string.isEmpty { return manifest["displayHintMap"][hint].string }
        if phase == .juggling || phase == .working {
            let key = phase == .juggling ? "jugglingTiers" : "workingTiers"
            let count = phase == .juggling ? subagents : working
            if let tier = manifest[key].array.first(where: { ($0["minSessions"].integer ?? 1) <= max(1, count) }) { return tier["file"].string }
        }
        return manifest["states"][phase.rawValue].array.first?.string ?? "clawd-idle-follow.svg"
    }
    public func restingPhase(idleFor: Double) -> DesktopClawdPhase {
        let sleep = seconds("", "mouseSleepTimeout", fallback: 60), deep = seconds("", "deepSleepTimeout", fallback: 600)
        if idleFor >= deep + 1 { return .sleeping }
        if idleFor >= deep { return .collapsing }
        if idleFor >= sleep + seconds("", "yawnDuration", fallback: 3) { return .dozing }
        if idleFor >= sleep { return .yawning }
        return .idle
    }
    public func hitBox(asset: String) -> CGRect {
        var value = manifest["fileHitBoxes"][asset]
        if value.isNull {
            let kind = manifest["sleepingHitboxFiles"].array.contains(.string(asset)) ? "sleeping" : manifest["wideHitboxFiles"].array.contains(.string(asset)) ? "wide" : "default"
            value = manifest["hitBoxes"][kind]
        }
        func number(_ key: String, _ fallback: Double) -> Double { Double(value[key].integer ?? Int(fallback)) }
        return CGRect(x: number("x", -1), y: number("y", 5), width: number("w", 17), height: number("h", 12))
    }
}

public enum DesktopClawdGeometry {
    /// AppKit screen coordinates may be negative. Fit the *whole* window into
    /// the nearest surviving visible frame after a display or Dock change.
    public static func fitted(_ frame: CGRect, to screens: [CGRect]) -> CGRect {
        guard !screens.isEmpty else { return frame }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let screen = screens.min { distance(center, $0) < distance(center, $1) }!
        let size = CGSize(width: min(frame.width, screen.width), height: min(frame.height, screen.height))
        return CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - size.width), y: min(max(frame.minY, screen.minY), screen.maxY - size.height), width: size.width, height: size.height)
    }
    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }
}

private extension Double { var positive: Double? { self > 0 ? self : nil } }
