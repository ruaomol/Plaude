import AppKit
import ApplicationServices

struct ClawdSelectionOwner: Equatable {
    let profile: String
    let session: String
    let callLifetime: String?
}

private func clawdGestureTap(_ proxy:CGEventTapProxy,_ type:CGEventType,_ event:CGEvent,_ info:UnsafeMutableRawPointer?)->Unmanaged<CGEvent>? {
    guard let info else { return .passUnretained(event) }
    return MainActor.assumeIsolated {
        Unmanaged<ClawdSelectionGestures>.fromOpaque(info).takeUnretainedValue().handle(type,event)
    }
}

/// Right-drag lasso and passive evidence for Orb's unchanged AX reader.
/// Left events pass through untouched. A plain right click is replayed intact;
/// only a right drag becomes a lasso.
@MainActor final class ClawdSelectionGestures {
    var onLasso: ((CGPoint,CGPoint,pid_t,Bool)->Void)?
    var onCancel: (() -> Void)?
    var onTextPointer: ((CGEventType, CGEvent) -> Void)?
    var canBeginLasso: () -> Bool = { true }
    var owner: () -> ClawdSelectionOwner? = { nil }
    private struct RightGesture {
        let down: CGEvent
        let origin: CGPoint
        let pid: pid_t
        let window: Int
        let owner: ClawdSelectionOwner?
        var dragging = false
    }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    var enabled = false
    private var attempted = 0.0
    private var right: RightGesture?
    private var suppressRightUp = false
    private let targetResolver: ((CGPoint)->(pid_t,Int)?)?
    private let replayEvents: (([CGEvent])->Void)?
    private static let replay: Int64 = 0x434c4155444558
    init(target:((CGPoint)->(pid_t,Int)?)?=nil,replay:(([CGEvent])->Void)?=nil) { targetResolver=target;replayEvents=replay }
    deinit {
        if let tap { CGEvent.tapEnable(tap:tap,enable:false);CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
    }
    func configure(enabled:Bool) {
        self.enabled = enabled
        guard enabled, tap == nil, ProcessInfo.processInfo.systemUptime-attempted > 1 else { return }
        attempted = ProcessInfo.processInfo.systemUptime
        let types:[CGEventType] = [.leftMouseDown,.leftMouseUp,.rightMouseDown,.rightMouseDragged,.rightMouseUp,.keyDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard AXIsProcessTrusted(), let tap = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:clawdGestureTap,userInfo:Unmanaged.passUnretained(self).toOpaque()) else { return }
        self.tap = tap; source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0)
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes) }
        CGEvent.tapEnable(tap:tap,enable:true)
    }
    func stop() {
        enabled = false; right = nil; suppressRightUp = false
        if let tap { CGEvent.tapEnable(tap:tap,enable:false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        source = nil; tap = nil
    }
    private func target(at point:CGPoint)->(pid_t,Int)? {
        if let targetResolver { return targetResolver(point) }
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return nil }
        for window in windows {
            guard let raw = window[kCGWindowBounds as String] as? [String:Any], let bounds = CGRect(dictionaryRepresentation:raw as CFDictionary), bounds.contains(point),
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32 else { continue }
            if pid == getpid(),let id=window[kCGWindowNumber as String] as? Int,NSApp.windows.contains(where:{$0.windowNumber==id && $0.ignoresMouseEvents}) { continue }
            return (pid,window[kCGWindowNumber as String] as? Int ?? 0)
        }
        return nil
    }
    private func cancelRightGesture() {
        guard let gesture = right else { return }
        right = nil
        suppressRightUp = true
        if gesture.dragging { onCancel?() }
    }
    func handle(_ type:CGEventType,_ event:CGEvent)->Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelRightGesture()
            if let tap { CGEvent.tapEnable(tap:tap,enable:true) }; return .passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.replay { return .passUnretained(event) }
        switch type {
        case .leftMouseDown, .leftMouseUp:
            // Observe before returning the unchanged event to the target app.
            // This captures the drag pasteboard revision before a drag starts,
            // even if the reader pipe is consumed after the drop has finished.
            if enabled { onTextPointer?(type, event) }
        case .rightMouseDown:
            suppressRightUp = false
            // An unavailable lasso must leave the original context-menu gesture
            // to the app, including apps that respond on press rather than release.
            guard enabled, canBeginLasso(), let target = target(at:event.location), target.0 != getpid(), let copy = event.copy() else { break }
            right = RightGesture(down: copy, origin: event.location, pid: target.0, window: target.1, owner: owner())
            return nil
        case .rightMouseDragged:
            if suppressRightUp { return nil }
            guard var gesture = right else { break }
            guard gesture.owner == owner() else { cancelRightGesture(); return nil }
            if !gesture.dragging && hypot(event.location.x-gesture.origin.x,event.location.y-gesture.origin.y) >= 8 {
                guard enabled, canBeginLasso() else { cancelRightGesture(); return nil }
                gesture.dragging = true
            }
            right = gesture
            if gesture.dragging { onLasso?(gesture.origin,event.location,gesture.pid,false) }
            return nil
        case .rightMouseUp:
            if suppressRightUp { suppressRightUp = false; return nil }
            guard let gesture = right else { break }
            if gesture.dragging, gesture.owner != owner() { cancelRightGesture(); suppressRightUp = false; return nil }
            right = nil
            if gesture.dragging { onLasso?(gesture.origin,event.location,gesture.pid,true) }
            else if let current = target(at:event.location), current.0 == gesture.pid, current.1 == gesture.window {
                // Preserve the user's original click, including its count and
                // modifiers. Never replay onto a replacement window.
                gesture.down.setIntegerValueField(.eventSourceUserData,value:Self.replay)
                event.setIntegerValueField(.eventSourceUserData,value:Self.replay)
                if let replayEvents { replayEvents([gesture.down,event]) }
                else { gesture.down.post(tap:.cgSessionEventTap); event.post(tap:.cgSessionEventTap) }
            }
            return nil
        case .keyDown:
            if event.getIntegerValueField(.keyboardEventKeycode) == 53, right?.dragging == true { cancelRightGesture(); return nil }
        default: break
        }
        return .passUnretained(event)
    }
}
