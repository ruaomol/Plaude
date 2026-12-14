import CoreGraphics
import Foundation

/// One stationary window keeps the toolbar pinned as the conversation grows.
struct PiriSelectionCardLayout: Equatable {
    struct Placement: Equatable {
        let toolbar: CGRect
        let opensBelow: Bool
    }

    struct SurfaceTransform: Equatable {
        let paintedRect: CGRect
        let cornerRadius: CGFloat
        let contentLift: CGFloat
        let shellOpacity: CGFloat
        let contentOpacity: CGFloat

        func contains(_ point: CGPoint) -> Bool {
            guard paintedRect.contains(point) else { return false }
            let r = max(0.001, min(cornerRadius, paintedRect.width / 2, paintedRect.height / 2))
            let inset = paintedRect.insetBy(dx: r, dy: r)
            let dx = max(0, inset.minX - point.x, point.x - inset.maxX) / r
            let dy = max(0, inset.minY - point.y, point.y - inset.maxY) / r
            return dx * dx + dy * dy <= 1
        }
    }

    struct Frame: Equatable {
        let toolbar: CGRect
        let card: CGRect?
        let restingCard: CGRect?
        let contentWidth: CGFloat
        let heightLimit: CGFloat
        let transform: SurfaceTransform?
        let window: CGRect

        func topLeft(_ rect: CGRect) -> CGPoint {
            CGPoint(x: rect.minX - window.minX, y: window.maxY - rect.maxY)
        }
    }

    static let seamGap: CGFloat = 8
    static let anchorGap: CGFloat = 8
    private static let outerBleed: CGFloat = 18
    private static let comfortableReplySpace: CGFloat = 228

    let toolbar: CGRect
    let visibleFrame: CGRect
    let opensBelow: Bool
    let maxCardWidth: CGFloat
    let heightLimit: CGFloat
    let window: CGRect

    /// Places the toolbar on the side of the selection anchor that leaves room for the reply card
    /// to bloom outward *away* from the selected text or lassoed region rather than covering it.
    static func placeToolbar(for anchor: CGRect, toolbarSize: CGSize, visibleFrame: CGRect) -> Placement {
        let width = min(toolbarSize.width, visibleFrame.width)
        let height = min(toolbarSize.height, visibleFrame.height)
        let x = clamp(round(anchor.midX - width * 0.5), visibleFrame.minX, max(visibleFrame.minX, visibleFrame.maxX - width))

        let belowToolbarMinY = anchor.minY - anchorGap - height
        let aboveToolbarMinY = anchor.maxY + anchorGap
        let roomBelowSelection = belowToolbarMinY - seamGap - visibleFrame.minY
        let roomAboveSelection = visibleFrame.maxY - (aboveToolbarMinY + height + seamGap)

        let canPlaceBelow = belowToolbarMinY >= visibleFrame.minY
        let canPlaceAbove = aboveToolbarMinY + height <= visibleFrame.maxY

        let placeBelowSelection: Bool
        if canPlaceBelow && roomBelowSelection >= comfortableReplySpace {
            placeBelowSelection = true
        } else if canPlaceAbove && roomAboveSelection >= comfortableReplySpace {
            placeBelowSelection = false
        } else if canPlaceBelow && !canPlaceAbove {
            placeBelowSelection = true
        } else if canPlaceAbove && !canPlaceBelow {
            placeBelowSelection = false
        } else {
            placeBelowSelection = roomBelowSelection >= roomAboveSelection
        }

        let rawY = placeBelowSelection ? belowToolbarMinY : aboveToolbarMinY
        let y = clamp(round(rawY), visibleFrame.minY, max(visibleFrame.minY, visibleFrame.maxY - height))
        let toolbar = CGRect(x: x, y: y, width: width, height: height)

        let spaceBelowToolbar = max(0, toolbar.minY - visibleFrame.minY - seamGap)
        let spaceAboveToolbar = max(0, visibleFrame.maxY - toolbar.maxY - seamGap)
        let opensBelow: Bool
        if placeBelowSelection && spaceBelowToolbar >= 156 {
            opensBelow = true
        } else if !placeBelowSelection && spaceAboveToolbar >= 156 {
            opensBelow = false
        } else {
            opensBelow = spaceBelowToolbar >= spaceAboveToolbar
        }
        return Placement(toolbar: toolbar, opensBelow: opensBelow)
    }

    static func clampToolbar(at origin: CGPoint, size: CGSize, to visibleFrame: CGRect) -> CGRect {
        let width = min(size.width, visibleFrame.width)
        let height = min(size.height, visibleFrame.height)
        return CGRect(x: clamp(origin.x, visibleFrame.minX, visibleFrame.maxX - width),
                      y: clamp(origin.y, visibleFrame.minY, visibleFrame.maxY - height),
                      width: width, height: height)
    }

    init(toolbar: CGRect, visibleFrame: CGRect, preferredOpensBelow: Bool? = nil) {
        self.toolbar = toolbar
        self.visibleFrame = visibleFrame
        let below = max(0, toolbar.minY - visibleFrame.minY - Self.seamGap)
        let above = max(0, visibleFrame.maxY - toolbar.maxY - Self.seamGap)
        if let preferredOpensBelow, (preferredOpensBelow ? below : above) >= 148 {
            opensBelow = preferredOpensBelow
        } else {
            opensBelow = below >= 164 || below >= above
        }
        let availableVertical = opensBelow ? below : above
        heightLimit = min(PiriWorkspaceMotion.maximumHeight, availableVertical)
        maxCardWidth = min(visibleFrame.width, max(toolbar.width, PiriOrbPlacement.standardWorkspaceWidth))

        let maxCardRect = Self.restingRect(
            toolbar: toolbar,
            visibleFrame: visibleFrame,
            opensBelow: opensBelow,
            width: maxCardWidth,
            height: max(PiriWorkspaceMotion.compactHeight, heightLimit)
        )
        window = toolbar.union(maxCardRect).insetBy(dx: -Self.outerBleed, dy: -Self.outerBleed).integral
    }

    func frame(height: CGFloat, width: CGFloat? = nil, targetWidth: CGFloat? = nil,
               progress: CGFloat, reduceMotion: Bool) -> Frame {
        let reveal = Self.clamp(progress, 0, 1)
        let minimumCardWidth = min(96, maxCardWidth)
        let desiredWidth = Self.clamp(width ?? maxCardWidth, minimumCardWidth, maxCardWidth)
        let layoutContentWidth = Self.clamp(targetWidth ?? desiredWidth, minimumCardWidth, maxCardWidth)
        guard reveal > 0.004, heightLimit > 0 else {
            return Frame(toolbar: toolbar, card: nil, restingCard: nil,
                         contentWidth: layoutContentWidth, heightLimit: heightLimit, transform: nil, window: window)
        }

        let available = opensBelow
            ? max(0, toolbar.minY - visibleFrame.minY - Self.seamGap)
            : max(0, visibleFrame.maxY - toolbar.maxY - Self.seamGap)
        let baseHeight = min(heightLimit, max(PiriWorkspaceMotion.compactHeight, height))
        let fittedHeight = min(available, baseHeight)
        let resting = Self.restingRect(
            toolbar: toolbar,
            visibleFrame: visibleFrame,
            opensBelow: opensBelow,
            width: desiredWidth,
            height: reduceMotion ? baseHeight : fittedHeight
        )
        let transform = makeTransform(resting: resting, progress: reveal, reduceMotion: reduceMotion)
        return Frame(
            toolbar: toolbar,
            card: transform.paintedRect,
            restingCard: resting,
            contentWidth: layoutContentWidth,
            heightLimit: heightLimit,
            transform: transform,
            window: window
        )
    }

    private func makeTransform(resting: CGRect, progress: CGFloat, reduceMotion: Bool) -> SurfaceTransform {
        // Keep type at its final line length. Animate the paper edge nearest the
        // toolbar and fade in the contents without a second blur on the words.
        let p = reduceMotion ? 1 : Self.clamp(progress, 0, 1)
        let scale = 0.97 + 0.03 * p
        let width = resting.width * scale
        let height = resting.height * scale
        let lift = (opensBelow ? 1.0 : -1.0) * min(6, Self.seamGap) * (1 - p)
        let y = opensBelow ? resting.maxY - height : resting.minY
        let painted = CGRect(x: resting.midX - width / 2, y: y + lift, width: width, height: height)
        return SurfaceTransform(
            paintedRect: painted,
            cornerRadius: min(PiriWorkspaceMotion.cornerRadius, min(width, height) / 2),
            contentLift: lift * 0.5,
            shellOpacity: reduceMotion ? progress : min(1, p / 0.72),
            contentOpacity: reduceMotion ? 1 : Self.smooth(p, from: 0, to: 0.8)
        )
    }

    private static func restingRect(toolbar: CGRect, visibleFrame: CGRect, opensBelow: Bool,
                                    width: CGFloat, height: CGFloat) -> CGRect {
        let clampedWidth = min(visibleFrame.width, width)
        let x = clamp(round(toolbar.midX - clampedWidth * 0.5),
                      visibleFrame.minX,
                      max(visibleFrame.minX, visibleFrame.maxX - clampedWidth))
        let y = opensBelow ? toolbar.minY - seamGap - height : toolbar.maxY + seamGap
        return CGRect(x: x, y: y, width: clampedWidth, height: height)
    }

    private static func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }

    private static func smooth(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        let t = clamp((value - start) / max(0.0001, end - start), 0, 1)
        return t * t * (3 - 2 * t)
    }

    static func validateFixtures() throws {
        let display = CGRect(x: -1400, y: 80, width: 1300, height: 790)

        // 1. Selection near top/middle places toolbar below selection and opens reply downward without covering selection.
        let upperAnchor = CGRect(x: -900, y: 680, width: 140, height: 24)
        let upperPlacement = placeToolbar(for: upperAnchor, toolbarSize: CGSize(width: 214, height: 42), visibleFrame: display)
        let upperLayout = Self(toolbar: upperPlacement.toolbar, visibleFrame: display, preferredOpensBelow: upperPlacement.opensBelow)
        let upperReply = upperLayout.frame(height: 240, progress: 1, reduceMotion: false)
        guard upperPlacement.opensBelow,
              upperPlacement.toolbar.maxY <= upperAnchor.minY,
              let upperCard = upperReply.card,
              !upperCard.intersects(upperAnchor),
              abs(upperCard.midX - upperPlacement.toolbar.midX) <= 1 else {
            throw fixtureFailure()
        }

        // 2. Selection near bottom places toolbar above selection and opens reply upward without covering selection.
        let lowerAnchor = CGRect(x: -900, y: 112, width: 140, height: 24)
        let lowerPlacement = placeToolbar(for: lowerAnchor, toolbarSize: CGSize(width: 214, height: 42), visibleFrame: display)
        let lowerLayout = Self(toolbar: lowerPlacement.toolbar, visibleFrame: display, preferredOpensBelow: lowerPlacement.opensBelow)
        let lowerReply = lowerLayout.frame(height: 240, progress: 1, reduceMotion: false)
        guard !lowerPlacement.opensBelow,
              lowerPlacement.toolbar.minY >= lowerAnchor.maxY,
              let lowerCard = lowerReply.card,
              !lowerCard.intersects(lowerAnchor),
              abs(lowerCard.midX - lowerPlacement.toolbar.midX) <= 1 else {
            throw fixtureFailure()
        }

        // 3. Window envelope stays 100% stationary across 0...1 reveal while toolbar never drifts by a single subpixel.
        for y in [650.0, 108.0] {
            let toolbar = CGRect(x: display.maxX - 214, y: y, width: 214, height: 42)
            let layout = Self(toolbar: toolbar, visibleFrame: display)
            let fixedWindow = layout.window
            var lastHeight: CGFloat = 0
            for step in 0...60 {
                let frame = layout.frame(height: 260, progress: CGFloat(step) / 60, reduceMotion: false)
                guard frame.window == fixedWindow else { throw fixtureFailure() }
                let point = frame.topLeft(toolbar)
                let actual = CGPoint(x: frame.window.minX + point.x, y: frame.window.maxY - point.y)
                if actual != CGPoint(x: toolbar.minX, y: toolbar.maxY) { throw fixtureFailure() }
                guard let card = frame.card else { continue }
                guard display.contains(card), card.height >= lastHeight, fixedWindow.contains(card) else {
                    throw fixtureFailure()
                }
                lastHeight = card.height
            }
            let settled = layout.frame(height: 260, progress: 1, reduceMotion: false)
            guard let settledCard = settled.card else { throw fixtureFailure() }
            let seam = layout.opensBelow ? toolbar.minY - settledCard.maxY : settledCard.minY - toolbar.maxY
            guard layout.opensBelow == (y == 650),
                  abs(seam - Self.seamGap) < 0.001,
                  settledCard.maxX == toolbar.maxX,
                  layout.frame(height: 260, progress: 0.2, reduceMotion: true).card
                    == layout.frame(height: 260, progress: 1, reduceMotion: true).card else {
                throw fixtureFailure()
            }
        }

        // A moved toolbar and its reply stay on the destination display, including at the corners.
        let destination = CGRect(x: 220, y: -740, width: 1080, height: 680)
        for origin in [CGPoint(x: 88, y: -790), CGPoint(x: 1380, y: -40)] {
            let toolbar = clampToolbar(at: origin, size: upperLayout.toolbar.size, to: destination)
            let moved = Self(toolbar: toolbar, visibleFrame: destination, preferredOpensBelow: upperLayout.opensBelow)
            let frame = moved.frame(height: 240, progress: 1, reduceMotion: false)
            guard destination.contains(toolbar), let card = frame.card, destination.contains(card),
                  frame.window.contains(toolbar), frame.window.contains(card), !toolbar.intersects(card) else {
                throw fixtureFailure()
            }
        }
    }

    private static func fixtureFailure() -> NSError {
        NSError(domain: "PiriSelectionCardLayout", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "选区回复展开时必须保持固定窗口包络与工具条坐标，并贴合屏幕边缘。"])
    }
}
