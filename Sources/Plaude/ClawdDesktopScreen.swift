import AppKit

/// Stable display IDs survive NSScreen object replacement, rotation and Space
/// changes. Capture bounds use Quartz coordinates; panel bounds use AppKit.
struct ClawdDesktopScreen: Equatable {
    let id: Int
    let frame: CGRect
    let visibleFrame: CGRect
    let captureFrame: CGRect
    static var current: [Self] {
        NSScreen.screens.compactMap { screen in
            guard let number=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return Self(id:number.intValue,frame:screen.frame,visibleFrame:screen.visibleFrame,captureFrame:CGDisplayBounds(number.uint32Value))
        }
    }
}
