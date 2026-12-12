import PiKit
import AppKit
import JavaScriptCore

/// Execute the pinned upstream geometry, rather than maintain a second port.
@MainActor enum ClawdOrbGeometry {
    private static let context: JSContext? = {
        guard let context = JSContext() else { return nil }
        let source = PlaudeEdition.resourceRoot.appendingPathComponent(".build/ChatSurface")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("ChatSurface")
        for file in ["companion-lasso.js", "companion-geometry.js"] {
            let location = bundled.flatMap { FileManager.default.fileExists(atPath: $0.appendingPathComponent(file).path) ? $0 : nil } ?? source
            guard let script = try? String(contentsOf: location.appendingPathComponent(file), encoding: .utf8) else { return nil }
            context.evaluateScript(script)
            guard context.exception == nil else { return nil }
        }
        return context
    }()
    static func closedRegion(_ points: [CGPoint]) -> CGRect? {
        guard let result = context?.objectForKeyedSubscript("ClawdLasso")?.objectForKeyedSubscript("findLargestClosedRegion")?.call(withArguments: [points.map { ["x": $0.x, "y": $0.y] }]), !result.isUndefined,
              let bounds = result.objectForKeyedSubscript("bounds")?.toDictionary() as? [String: Double] else { return nil }
        return rect(bounds)
    }
    static func adjusted(_ rect: CGRect, delta: CGPoint, corner: String?, display: CGRect) -> CGRect? {
        let method = corner == nil ? "moveRect" : "resizeRect"
        var arguments: [Any] = [json(rect)]
        if let corner { arguments.append(corner) }
        arguments += [delta.x, delta.y, json(display)]
        guard let result = context?.objectForKeyedSubscript("ClawdLasso")?.objectForKeyedSubscript(method)?.call(withArguments: arguments)?.toDictionary() as? [String: Double] else { return nil }
        return self.rect(result)
    }
    static func toolbar(anchor: [String: Double], screen: CGRect, size: CGSize) -> CGRect? {
        guard let result = context?.objectForKeyedSubscript("ClawdOverlay")?.objectForKeyedSubscript("selectionToolbarBounds")?.call(withArguments: [anchor, ["width": size.width, "height": size.height], json(screen)])?.toDictionary() as? [String: Double] else { return nil }
        return rect(result)
    }
    private static func json(_ rect: CGRect) -> [String: Double] { ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height] }
    private static func rect(_ value: [String: Double]) -> CGRect? {
        guard let x = value["x"], let y = value["y"], let width = value["width"], let height = value["height"], [x, y, width, height].allSatisfy(\.isFinite), width > 0, height > 0 else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }
    static func fromQuartz(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height) }
    static func toQuartz(_ rect: CGRect) -> CGRect { fromQuartz(rect) }
}
