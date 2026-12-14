import CoreGraphics
import Foundation

/// Screen coordinates for the voice orb are independent of the panel used to draw it.
struct PiriOrbPlacement {
    static let preferenceKey = "floatingOrbPlacement"
    static let standardPanelSize = CGSize(width: 456, height: 520)
    static let standardWorkspaceWidth: CGFloat = 328
    static let orbRadius: CGFloat = 36
    private static let workspaceGap: CGFloat = 4
    private static let sideGap: CGFloat = 12
    private static let maximumWorkspaceHeight: CGFloat = 408

    struct Saved: Codable, Equatable {
        let displayID: String
        let x: CGFloat
        let y: CGFloat

        init(displayID: String, center: CGPoint, visibleFrame frame: CGRect) {
            self.displayID = displayID
            x = frame.width > 0 ? PiriOrbPlacement.clamp((center.x - frame.minX) / frame.width, 0, 1) : 0.5
            y = frame.height > 0 ? PiriOrbPlacement.clamp((center.y - frame.minY) / frame.height, 0, 1) : 0.5
        }

        var isValid: Bool { !displayID.isEmpty && (0...1).contains(x) && (0...1).contains(y) }

        func center(in frame: CGRect) -> CGPoint {
            CGPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y)
        }
    }

    /// AppKit frame with a top-left-relative layout, shared by SwiftUI and native hit routing.
    struct Layout: Equatable {
        var panelSize = PiriOrbPlacement.standardPanelSize
        var orbCenter = CGPoint(x: PiriOrbPlacement.standardPanelSize.width / 2, y: 43)
        var workspaceWidth = PiriOrbPlacement.standardWorkspaceWidth
        var workspaceHeightLimit = PiriOrbPlacement.maximumWorkspaceHeight
        var opensAbove = false
        /// Positive values lead to the orb's right, negative values to its left.
        var lateralDock: CGFloat = 0
        var workspaceViewport: CGRect?

        fileprivate var besideAmount: CGFloat {
            PiriOrbPlacement.smooth((abs(lateralDock) - 0.62) / 0.38)
        }

        func workspaceRect(height: CGFloat, width: CGFloat? = nil) -> CGRect {
            let panel = CGRect(origin: .zero, size: panelSize)
            let bounds = workspaceViewport.map { $0.intersection(panel) } ?? panel
            guard !bounds.isEmpty else { return .zero }
            let width = min(bounds.width, workspaceWidth, max(1, width ?? workspaceWidth))
            let height = min(bounds.height, max(1, height))
            let orbDistance = PiriOrbPlacement.orbRadius + PiriOrbPlacement.workspaceGap
            let sideDistance = PiriOrbPlacement.orbRadius + PiriOrbPlacement.sideGap
            let centeredX = PiriOrbPlacement.clamp(orbCenter.x - width / 2, bounds.minX, bounds.maxX - width)
            let sideX = lateralDock >= 0 ? orbCenter.x + sideDistance : orbCenter.x - sideDistance - width
            let across = PiriOrbPlacement.smooth(abs(lateralDock) / 0.62)
            let x = centeredX + (sideX - centeredX) * across

            let verticalY = opensAbove ? orbCenter.y - orbDistance - height : orbCenter.y + orbDistance
            let sideY = PiriOrbPlacement.clamp(orbCenter.y - height / 2, bounds.minY, bounds.maxY - height)
            // Clear the orb horizontally before sliding the card up or down alongside it.
            let y = verticalY + (sideY - verticalY) * besideAmount
            return CGRect(x: PiriOrbPlacement.clamp(x, bounds.minX, bounds.maxX - width),
                          y: PiriOrbPlacement.clamp(y, bounds.minY, bounds.maxY - height),
                          width: width, height: height)
        }
    }

    let frame: CGRect
    let center: CGPoint
    let layout: Layout

    static func defaultCenter(in visibleFrame: CGRect) -> CGPoint {
        CGPoint(x: visibleFrame.maxX - 52, y: visibleFrame.maxY - 43)
    }

    init(center requested: CGPoint, visibleFrame screen: CGRect, wasAbove: Bool? = nil) {
        let edge = Self.orbRadius + 7
        let safe = screen.insetBy(dx: min(edge, screen.width / 2), dy: min(edge, screen.height / 2))
        let center = CGPoint(x: Self.clamp(requested.x, safe.minX, safe.maxX),
                             y: Self.clamp(requested.y, safe.minY, safe.maxY))
        let size = CGSize(width: min(Self.standardPanelSize.width, screen.width),
                          height: min(Self.standardPanelSize.height, screen.height))
        let screenSpace = CGRect(origin: .zero, size: screen.size)
        let viewport = screenSpace.insetBy(dx: min(16, screen.width * 0.10), dy: min(10, screen.height * 0.10))
        let orb = CGPoint(x: center.x - screen.minX, y: screen.maxY - center.y)
        let distance = Self.orbRadius + Self.workspaceGap
        let below = viewport.maxY - orb.y - distance
        let above = orb.y - distance - viewport.minY
        // Prefer a downward card once it fits in full. A small dead band avoids flips at mid-screen.
        let opensAbove = below < Self.maximumWorkspaceHeight
            && (abs(above - below) < 18 ? wasAbove ?? (above > below) : above > below)
        let cardWidth = min(Self.standardWorkspaceWidth, viewport.width)
        let centerFraction = orb.x / max(1, screen.width) - 0.5
        let sideDirection: CGFloat = centerFraction < 0 ? 1 : -1
        let spaceToSide = centerFraction < 0 ? viewport.maxX - orb.x : orb.x - viewport.minX
        let sideClearance = spaceToSide - Self.orbRadius - Self.sideGap - cardWidth
        let sideAmount = Self.clamp((abs(centerFraction) - 0.14) / 0.15, 0, 1) * Self.smooth(sideClearance / 96)

        // Evaluate the available screen first. Enclose both the orb and the largest
        // possible card in one transparent native window without moving either anchor.
        var docked = Layout(panelSize: screen.size, orbCenter: orb, workspaceWidth: cardWidth,
                            opensAbove: opensAbove, lateralDock: sideDirection * sideAmount,
                            workspaceViewport: viewport)
        let verticalCapacity = max(1, opensAbove ? above : below)
        let capacity = verticalCapacity + (viewport.height - verticalCapacity) * docked.besideAmount
        docked.workspaceHeightLimit = min(Self.maximumWorkspaceHeight, max(1, capacity))
        let card = docked.workspaceRect(height: docked.workspaceHeightLimit)
        let orbBounds = CGRect(x: orb.x - edge, y: orb.y - edge, width: edge * 2, height: edge * 2)
        let envelope = orbBounds.union(card)
        let origin = CGPoint(x: Self.clamp(envelope.midX - size.width / 2, 0, screen.width - size.width),
                             y: Self.clamp(envelope.midY - size.height / 2, 0, screen.height - size.height))

        self.center = center
        frame = CGRect(x: screen.minX + origin.x, y: screen.maxY - origin.y - size.height,
                       width: size.width, height: size.height)
        docked.panelSize = size
        docked.orbCenter = CGPoint(x: orb.x - origin.x, y: orb.y - origin.y)
        docked.workspaceViewport = viewport.offsetBy(dx: -origin.x, dy: -origin.y)
        layout = docked
    }

    private static func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        min(max(lower, value), upper)
    }

    private static func smooth(_ fraction: CGFloat) -> CGFloat {
        let t = clamp(fraction, 0, 1)
        return t * t * (3 - 2 * t)
    }

    static func validateFixtures() throws {
        struct Failure: LocalizedError {
            let errorDescription: String?
            init(_ description: String) { errorDescription = description }
        }

        let visibleFrame = CGRect(x: -1_500, y: 115, width: 1_440, height: 820)
        let original = PiriOrbPlacement(center: defaultCenter(in: visibleFrame), visibleFrame: visibleFrame)
        let defaultCard = original.layout.workspaceRect(height: 46)
        guard original.center == defaultCenter(in: visibleFrame), original.layout.orbCenter.y == 43,
              defaultCard.maxX == original.layout.orbCenter.x - Self.orbRadius - Self.sideGap,
              defaultCard.midY == original.layout.orbCenter.y else {
            throw Failure("The original top-right orb must remain in place and dock its card inward.")
        }
        let bottomLeft = CGPoint(x: visibleFrame.minX + 48, y: visibleFrame.minY + 48)
        let moved = PiriOrbPlacement(center: bottomLeft, visibleFrame: visibleFrame)
        let card = moved.layout.workspaceRect(height: moved.layout.workspaceHeightLimit)
        guard moved.center == bottomLeft, moved.layout.opensAbove,
              moved.frame.contains(bottomLeft), CGRect(origin: .zero, size: moved.frame.size).contains(card),
              card.minX == moved.layout.orbCenter.x + Self.orbRadius + Self.sideGap,
              card.maxY <= moved.layout.panelSize.height - 10 else {
            throw Failure("An orb near the lower left must dock rightward and lift a tall reply within the screen.")
        }

        let centered = PiriOrbPlacement(center: CGPoint(x: visibleFrame.midX, y: visibleFrame.midY), visibleFrame: visibleFrame)
        let narrowCenter = centered.layout.workspaceRect(height: 46, width: 96)
        let fullCenter = centered.layout.workspaceRect(height: 210)
        guard narrowCenter.midX == centered.layout.orbCenter.x, fullCenter.midX == narrowCenter.midX,
              abs(narrowCenter.midY - centered.layout.orbCenter.y) >= Self.orbRadius + narrowCenter.height / 2 else {
            throw Failure("Both compact transcription and full replies must center on the orb in the screen's middle.")
        }

        for fraction in [0.18, 0.82] {
            let layout = PiriOrbPlacement(center: CGPoint(x: visibleFrame.minX + fraction * visibleFrame.width,
                                                          y: visibleFrame.midY), visibleFrame: visibleFrame).layout
            let capsule = layout.workspaceRect(height: 46, width: 96)
            let reply = layout.workspaceRect(height: 240)
            let expectedEdge = layout.orbCenter.x + (fraction < 0.5 ? 1 : -1) * (Self.orbRadius + Self.sideGap)
            let capsuleEdge = fraction < 0.5 ? capsule.minX : capsule.maxX
            let replyEdge = fraction < 0.5 ? reply.minX : reply.maxX
            guard abs(capsuleEdge - expectedEdge) < 0.0001, abs(replyEdge - expectedEdge) < 0.0001,
                  capsule.midY == layout.orbCenter.y, reply.midY == capsule.midY else {
                throw Failure("Side-docked cards must hold the same inward edge as transcription widens into a reply.")
            }
        }

        let narrowScreen = CGRect(x: 900, y: -760, width: 320, height: 660)
        let constrained = PiriOrbPlacement(center: CGPoint(x: narrowScreen.minX + 45, y: narrowScreen.midY),
                                            visibleFrame: narrowScreen).layout
        let fallback = constrained.workspaceRect(height: constrained.workspaceHeightLimit)
        guard constrained.lateralDock == 0, fallback.height > 200,
              CGRect(origin: .zero, size: constrained.panelSize).contains(fallback) else {
            throw Failure("Narrow displays must use a readable vertical card instead of clipping a side dock.")
        }

        let tightScreen = CGRect(x: 500, y: -300, width: 480, height: 640)
        for (screen, yFraction, height) in [(visibleFrame, 0.5, 200.0), (tightScreen, 0.31, 408.0)] {
            var previousCenter: CGPoint?
            for step in 0...180 {
                let point = CGPoint(x: screen.minX + CGFloat(step) * screen.width / 180,
                                    y: screen.minY + screen.height * yFraction)
                let placement = PiriOrbPlacement(center: point, visibleFrame: screen)
                let layout = placement.layout
                let card = layout.workspaceRect(height: min(height, layout.workspaceHeightLimit))
                let screenCard = CGPoint(x: placement.frame.minX + card.midX, y: placement.frame.maxY - card.midY)
                let orb = CGRect(x: layout.orbCenter.x - orbRadius, y: layout.orbCenter.y - orbRadius,
                                 width: orbRadius * 2, height: orbRadius * 2)
                let panel = CGRect(origin: .zero, size: layout.panelSize).insetBy(dx: -0.0001, dy: -0.0001)
                guard panel.contains(card), !card.intersects(orb),
                      previousCenter.map({ hypot($0.x - screenCard.x, $0.y - screenCard.y) < 30 }) ?? true else {
                    throw Failure("Dragging through the center must keep the card in bounds and slide smoothly around the orb.")
                }
                previousCenter = screenCard
            }
        }
        let bookmark = Saved(displayID: "external", center: moved.center, visibleFrame: visibleFrame)
        let copy = try JSONDecoder().decode(Saved.self, from: JSONEncoder().encode(bookmark))
        let resized = CGRect(x: 0, y: 0, width: 2_560, height: 1_440)
        let restored = PiriOrbPlacement(center: copy.center(in: resized), visibleFrame: resized)
        guard copy == bookmark, copy.isValid, restored.layout.opensAbove,
              abs(restored.center.x / resized.width - copy.x) < 0.00001,
              abs(restored.center.y / resized.height - copy.y) < 0.00001 else {
            throw Failure("Remembered positions must preserve display identity and relative position across resizing.")
        }
    }
}
