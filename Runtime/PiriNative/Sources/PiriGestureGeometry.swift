import AppKit
import Combine
import ImageIO
import QuartzCore
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum PiriGestureGeometry {
    private static var primaryTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    static func appKit(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static func quartz(_ rect: CGRect) -> CGRect { appKit(rect) }

    static func appKit(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryTop - point.y)
    }

    static func quartz(_ point: CGPoint) -> CGPoint { appKit(point) }

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

