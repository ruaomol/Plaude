import CoreGraphics
import Foundation
import ObjectiveC.runtime

/// A session-only display, held only while a task has parked a window. DeskPad and
/// VirtualDisplayKit document this optional CoreGraphics runtime surface.
@MainActor
final class PiriVirtualDisplay {
    private static weak var current: PiriVirtualDisplay?
    static var activeID: CGDirectDisplayID? { current?.bounds == nil ? nil : current?.id }
    private let display: AnyObject
    private let id: CGDirectDisplayID

    var bounds: CGRect? {
        let frame = CGDisplayBounds(id)
        return CGDisplayIsActive(id) != 0 && id != CGMainDisplayID() && !frame.isEmpty ? frame : nil
    }

    init() throws {
        guard Self.current == nil else { throw Failure("已有一个任务在使用 Plaude 虚拟屏。") }
        let width: UInt32 = 2560
        let height: UInt32 = 1600
        guard let descriptor = Self.make("CGVirtualDisplayDescriptor"),
              let settings = Self.make("CGVirtualDisplaySettings") else { throw Self.unsupported }
        typealias SetObject = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        typealias SetUInt = @convention(c) (AnyObject, Selector, UInt32) -> Void
        typealias SetSize = @convention(c) (AnyObject, Selector, CGSize) -> Void
        typealias InitMode = @convention(c) (AnyObject, Selector, UInt, UInt, Double) -> Unmanaged<AnyObject>?
        typealias InitDisplay = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?
        typealias Apply = @convention(c) (AnyObject, Selector, AnyObject) -> ObjCBool
        typealias Identifier = @convention(c) (AnyObject, Selector) -> CGDirectDisplayID

        func setObject(_ object: AnyObject, _ setter: String, _ value: AnyObject) -> Bool {
            guard let (method, selector) = Self.method(object, setter, as: SetObject.self) else { return false }
            method(object, selector, value)
            return true
        }
        func setUInt(_ object: AnyObject, _ setter: String, _ value: UInt32) -> Bool {
            guard let (method, selector) = Self.method(object, setter, as: SetUInt.self) else { return false }
            method(object, selector, value)
            return true
        }

        guard setObject(descriptor, "setName:", "Plaude 工作屏" as NSString),
              setObject(descriptor, "setDispatchQueue:", DispatchQueue.main),
              setUInt(descriptor, "setMaxPixelsWide:", width),
              setUInt(descriptor, "setMaxPixelsHigh:", height),
              setUInt(descriptor, "setVendorID:", 0x5049),
              setUInt(descriptor, "setProductID:", 0x5249),
              setUInt(descriptor, "setSerialNum:", 1),
              let (setSize, sizeSelector) = Self.method(descriptor, "setSizeInMillimeters:", as: SetSize.self),
              setUInt(settings, "setHiDPI:", 0),
              let mode = Self.initialize("CGVirtualDisplayMode", "initWithWidth:height:refreshRate:", as: InitMode.self,
                                         call: { $0($1, $2, UInt(width), UInt(height), 60) }),
              setObject(settings, "setModes:", [mode] as NSArray) else { throw Self.unsupported }
        setSize(descriptor, sizeSelector, CGSize(width: 550, height: 344))

        let existing = try Self.onlineDisplays()
        guard let screen = Self.initialize("CGVirtualDisplay", "initWithDescriptor:", as: InitDisplay.self,
                                           call: { $0($1, $2, descriptor) }),
              let (apply, applySelector) = Self.method(screen, "applySettings:", as: Apply.self),
              let (identifier, idSelector) = Self.method(screen, "displayID", as: Identifier.self),
              apply(screen, applySelector, settings).boolValue else { throw Self.unsupported }

        let displayID = identifier(screen, idSelector)
        guard displayID != 0, !existing.contains(displayID), displayID != CGMainDisplayID() else {
            throw Self.unsupported
        }
        try Self.place(displayID, beside: existing)
        self.display = screen
        self.id = displayID
        Self.current = self
    }

    private static func onlineDisplays() throws -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { throw unsupported }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { throw unsupported }
        return Array(displays.prefix(Int(count)))
    }

    private static func place(_ id: CGDirectDisplayID, beside existing: [CGDirectDisplayID]) throws {
        let frames = existing.map(CGDisplayBounds)
        guard let right = frames.map(\.maxX).max(), let top = frames.map(\.minY).min() else { throw unsupported }
        let frame = CGDisplayBounds(id)
        if !frame.isEmpty, !frames.contains(where: { $0.intersects(frame) }) { return }

        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { throw unsupported }
        guard CGConfigureDisplayOrigin(config, id, Int32(right.rounded(.up)), Int32(top.rounded(.down))) == .success else {
            CGCancelDisplayConfiguration(config)
            throw unsupported
        }
        guard CGCompleteDisplayConfiguration(config, .forSession) == .success else { throw unsupported }
    }

    private static func make(_ name: String) -> AnyObject? {
        typealias Initialize = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        return initialize(name, "init", as: Initialize.self, call: { $0($1, $2) })
    }

    private static func initialize<T>(_ name: String, _ initName: String, as type: T.Type,
                                      call: (T, AnyObject, Selector) -> Unmanaged<AnyObject>?) -> AnyObject? {
        typealias Allocate = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let allocSelector = NSSelectorFromString("alloc")
        let initSelector = NSSelectorFromString(initName)
        guard let cls = NSClassFromString(name),
              let allocation = class_getClassMethod(cls, allocSelector),
              let initializer = class_getInstanceMethod(cls, initSelector),
              let raw = unsafeBitCast(method_getImplementation(allocation), to: Allocate.self)(cls, allocSelector) else {
            return nil
        }
        // Objective-C's init family consumes the +1 allocation and returns its result at +1.
        return call(unsafeBitCast(method_getImplementation(initializer), to: type), raw.takeUnretainedValue(), initSelector)?
            .takeRetainedValue()
    }

    private static func method<T>(_ object: AnyObject, _ name: String, as type: T.Type) -> (T, Selector)? {
        let selector = NSSelectorFromString(name)
        guard let cls = object_getClass(object), let implementation = class_getInstanceMethod(cls, selector) else { return nil }
        return (unsafeBitCast(method_getImplementation(implementation), to: type), selector)
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private static var unsupported: Failure { Failure("这台 Mac 未能建立 Plaude 虚拟屏。") }
}
