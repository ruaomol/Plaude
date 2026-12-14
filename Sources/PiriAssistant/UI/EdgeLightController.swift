import AppKit

/// Retained as a lightweight stub; macOS Siri keeps the desktop crisp without a full-screen blur overlay.
@MainActor
final class EdgeLightController {
    init(controller: PiriController, settings: PiriSettings) {}
    func update(for phase: PiriPhase, screen: NSScreen?) {}
    func dismiss() {}
}
