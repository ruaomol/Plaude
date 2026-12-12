import Foundation
import CoreGraphics

/// The renderer's top/end popup: 8 pt anchor gap, 16 pt viewport collision
/// padding, 640 pt content ceiling. The caller measures current content each pass.
public enum PopoverGeometry {
    public static func sideFrame(window: CGSize, anchor: CGRect, ideal: CGSize) -> CGRect {
        let margin = 16.0, gap = 6.0
        let width = min(max(1, ideal.width), max(1, window.width - 2 * margin))
        let height = min(max(1, ideal.height), 640, max(1, window.height - 2 * margin))
        let right = anchor.maxX + gap
        let left = anchor.minX - width - gap
        let x = min(max(margin, right + width <= window.width - margin ? right : left), max(margin, window.width - width - margin))
        let y = min(max(margin, anchor.minY - 4), max(margin, window.height - height - margin))
        return CGRect(x: x, y: y, width: width, height: height)
    }
    public static func frame(window: CGSize, anchor: CGRect, ideal: CGSize, alignEnd: Bool = true) -> CGRect {
        let margin = min(16.0, max(0, min(window.width, window.height) / 4))
        let gap = 8.0
        let width = min(max(1, ideal.width), max(1, window.width - 2 * margin))
        let above = max(0, anchor.minY - gap - margin)
        let below = max(0, window.height - anchor.maxY - gap - margin)
        let top = ideal.height <= above || above >= below
        let height = min(max(1, ideal.height), 640, max(1, top ? above : below))
        let x = min(max(margin, alignEnd ? anchor.maxX - width : anchor.minX), max(margin, window.width - margin - width))
        let proposedY = top ? anchor.minY - gap - height : anchor.maxY + gap
        let y = min(max(margin, proposedY), max(margin, window.height - margin - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
