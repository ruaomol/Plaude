import AppKit
@testable import Plaude

@main @MainActor struct SelectionGestureChecks {
    static func mouse(_ type:CGEventType,_ point:CGPoint=CGPoint(x:10,y:10),ctrl:Bool=false)->CGEvent {
        let event=CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:type == .rightMouseDown || type == .rightMouseDragged || type == .rightMouseUp ? .right:.left)!
        if ctrl { event.flags.insert(.maskControl) };return event
    }
    static func checkSelectionIntent() {
        var intent = ClawdSelectionIntent()
        let bounds = CGRect(x: 100, y: 100, width: 200, height: 30)
        let start = CGPoint(x: 110, y: 112), end = CGPoint(x: 280, y: 114)
        intent.begin(at: start, dragRevision: 10)
        precondition(!intent.accepts(anchor: end, bounds: bounds, dragRevision: 10, now: 1), "An active drag is not a completed selection")
        intent.end(at: end, now: 1)
        precondition(intent.matches(anchor: end, dragRevision: 10, now: 1.1), "The alternate geometry reader must remain tied to the same release")
        precondition(intent.accepts(anchor: end, bounds: bounds, dragRevision: 10, now: 1.1), "Ordinary left text selection must pass")
        precondition(!intent.accepts(anchor: end, bounds: bounds, dragRevision: 11, now: 1.1), "Dragging selected text/files/images changes the native drag pasteboard")
        precondition(!intent.accepts(anchor: CGPoint(x: 281, y: 114), bounds: bounds, dragRevision: 10, now: 1.1), "A stale AX release cannot attach to another gesture")
        precondition(!intent.accepts(anchor: end, bounds: bounds, dragRevision: 10, now: 3.1), "An expired AX result must not open a toolbar")
        intent.begin(at: CGPoint(x: 150, y: 50), dragRevision: 11)
        intent.end(at: end, now: 4)
        precondition(!intent.accepts(anchor: end, bounds: bounds, dragRevision: 11, now: 4.1), "A titlebar/control drag must not report focused old text")
        intent.begin(at: start, dragRevision: 12)
        intent.end(at: end, now: 5)
        for missing: CGRect? in [nil, .zero, CGRect(x: 100, y: 100, width: CGFloat.infinity, height: 20)] {
            precondition(!intent.accepts(anchor: end, bounds: missing, dragRevision: 12, now: 5.1), "Unusable geometry cannot establish selection intent")
        }
        // Real Chromium AXBoundsForRange was {0,1080,0,0}; its TextMarker API
        // returned actual screen geometry. Recover the rectangle, not the gate.
        let browserStart = CGPoint(x: 2821.55078125, y: 441.95703125), browserEnd = CGPoint(x: 2857.93359375, y: 476.81640625)
        intent.begin(at: browserStart, dragRevision: 12); intent.end(at: browserEnd, now: 5)
        precondition(!intent.accepts(anchor: browserEnd, bounds: CGRect(x: 0, y: 1080, width: 0, height: 0), dragRevision: 12, now: 5.1))
        precondition(intent.accepts(anchor: browserEnd, bounds: CGRect(x: 2677, y: 438, width: 390, height: 40), dragRevision: 12, now: 5.2), "Real browser TextMarker bounds should restore ordinary selection")
        precondition(!intent.accepts(anchor: browserEnd, bounds: CGRect(x: 2677, y: 438, width: 390, height: 40), dragRevision: 13, now: 5.2), "Recovered geometry must not bypass native drag/drop evidence")
        intent.begin(at: start, dragRevision: 13)
        precondition(!intent.accepts(anchor: end, bounds: bounds, dragRevision: 13, now: 5.1), "A new press retires the previous AX result")
        intent.end(at: end, now: 6);intent.cancel()
        precondition(!intent.accepts(anchor: end, bounds: bounds, dragRevision: 13, now: 6.1), "Cancelled gestures cannot reopen selection")
    }
    static func main() throws {
        var owner:pid_t=70001,window=20,replays=0,strokes=0,ended=false,cancelled=false
        var textPointers = [CGEventType]()
        let gestures=ClawdSelectionGestures(target:{_ in (owner,window)},replay:{ events in precondition(events.count==2);replays += 1 })
        gestures.enabled=true
        gestures.onTextPointer = { type, _ in textPointers.append(type) }
        for type:CGEventType in [.leftMouseDown,.leftMouseDragged,.leftMouseUp] {
            for ctrl in [false,true] {
                let event=mouse(type,ctrl:ctrl)
                precondition(gestures.handle(type,event) != nil)
                precondition(event.flags.contains(.maskControl) == ctrl,"The lasso adapter modified ordinary selection")
            }
        }
        precondition(textPointers == [.leftMouseDown,.leftMouseDown,.leftMouseUp,.leftMouseUp], "Selection evidence must observe only the untouched left press/release")
        checkSelectionIntent()
        owner=getpid()
        let main=mouse(.leftMouseDown,ctrl:true)
        _=gestures.handle(.leftMouseDown,main)
        precondition(main.flags.contains(.maskControl),"Main interface modifier selection was intercepted")
        precondition(gestures.handle(.rightMouseDown,mouse(.rightMouseDown)) != nil)
        owner=70001
        precondition(gestures.handle(.rightMouseDown,mouse(.rightMouseDown)) == nil)
        precondition(gestures.handle(.rightMouseUp,mouse(.rightMouseUp)) == nil && replays==1)
        _=gestures.handle(.rightMouseDown,mouse(.rightMouseDown));window=21
        _=gestures.handle(.rightMouseUp,mouse(.rightMouseUp));precondition(replays==1,"Replayed a stale click into a replacement window")
        gestures.onLasso={_,_,pid,finished in precondition(pid==owner);strokes += 1;ended=finished }
        _=gestures.handle(.rightMouseDown,mouse(.rightMouseDown))
        _=gestures.handle(.rightMouseDragged,mouse(.rightMouseDragged,CGPoint(x:90,y:60)))
        gestures.enabled=false // capture itself pauses new gestures, not this drag
        _=gestures.handle(.rightMouseUp,mouse(.rightMouseUp,CGPoint(x:90,y:60)))
        precondition(strokes==2 && ended && replays==1)
        gestures.enabled=true;gestures.onCancel={cancelled=true}
        _=gestures.handle(.rightMouseDown,mouse(.rightMouseDown))
        _=gestures.handle(.rightMouseDragged,mouse(.rightMouseDragged,CGPoint(x:90,y:60)))
        let esc=CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:true)!
        precondition(gestures.handle(.keyDown,esc)==nil && cancelled)
        precondition(gestures.handle(.rightMouseUp,mouse(.rightMouseUp))==nil && replays==1)
        // Dialing, full attachments or a busy call may block a new screen
        // capture while ordinary text selection and right-click still work.
        var canStart = false
        var call = ClawdSelectionOwner(profile: "profile", session: "shared-session", callLifetime: "old-call")
        gestures.canBeginLasso = { canStart }
        gestures.owner = { call }
        precondition(gestures.handle(.rightMouseDown,mouse(.rightMouseDown)) != nil)
        precondition(gestures.handle(.rightMouseDragged,mouse(.rightMouseDragged,CGPoint(x:90,y:60))) != nil)
        precondition(gestures.handle(.rightMouseUp,mouse(.rightMouseUp)) != nil)
        _=gestures.handle(.leftMouseDown,mouse(.leftMouseDown))
        _=gestures.handle(.leftMouseUp,mouse(.leftMouseUp))
        precondition(textPointers.suffix(2).elementsEqual([.leftMouseDown,.leftMouseUp]))
        canStart = true; cancelled = false
        let beforeHandoff = strokes
        _=gestures.handle(.rightMouseDown,mouse(.rightMouseDown))
        call = ClawdSelectionOwner(profile: "profile", session: "shared-session", callLifetime: "new-call")
        precondition(gestures.handle(.rightMouseDragged,mouse(.rightMouseDragged,CGPoint(x:90,y:60))) == nil)
        precondition(gestures.handle(.rightMouseUp,mouse(.rightMouseUp)) == nil)
        precondition(strokes == beforeHandoff && !cancelled, "An armed press cannot start a lasso in the new call")
        // A tap suspension must never dismiss an unrelated button-started
        // capture. It only retires a stroke this tap actually owns.
        _=gestures.handle(.tapDisabledByTimeout,mouse(.rightMouseDown))
        precondition(!cancelled)
        _=gestures.handle(.rightMouseDown,mouse(.rightMouseDown))
        _=gestures.handle(.rightMouseDragged,mouse(.rightMouseDragged,CGPoint(x:90,y:60)))
        call = ClawdSelectionOwner(profile: "profile", session: "shared-session", callLifetime: nil)
        precondition(gestures.handle(.rightMouseUp,mouse(.rightMouseUp,CGPoint(x:90,y:60))) == nil)
        precondition(strokes == beforeHandoff+1 && cancelled && !ended, "A drag from the ended call cannot deliver its release to desktop")
        gestures.stop()
        let report:[String:Any]=["ordinaryLeftSelectionUntouched":true,"mainInterfaceUnaffected":true,"rightClickPreserved":true,"staleClickRejected":true,"rightDragLasso":true,"activeDragSurvivesCapturePause":true,"escapeConsumesRelease":true,"objectDragDoesNotReuseSelectedText":true,"lateAXSelectionRejected":true,"nativeDragPasteboardRejected":true,"selectionEvidenceDoesNotConsumeLeftEvents":true,"unavailableLassoLeavesNativeRightClick":true,"callHandoffRejectsArmedAndActiveStrokes":true,"idleTapTimeoutLeavesOtherCaptureAlone":true]
        let folder=URL(fileURLWithPath:CommandLine.arguments[1]);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("selection-gestures.json"))
        print("PASS: ordinary left selection, native right-click, lasso/capture pause, stale windows, call lifetime handoff and Escape")
    }
}
