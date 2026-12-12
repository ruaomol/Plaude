import Foundation
import CoreGraphics

/// Suggestions remain in document flow below the composer. Long lists scroll
/// within this viewport, leaving the composer and dismissal controls reachable.
public enum SuggestionPanelLayout {
    public static func height(preferred: CGFloat, viewport: CGFloat) -> CGFloat {
        min(max(0, preferred), max(0, viewport), max(140, viewport * 0.42))
    }
}
