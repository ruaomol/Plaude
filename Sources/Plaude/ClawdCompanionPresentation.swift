import AppKit
import Combine

/// Coopanion's explicit input and pointer-entry speech, on Clawd's actor.
/// This owns window presentation only, never a request, draft or permission.
@MainActor final class ClawdCompanionPresentation: ObservableObject {
    enum Lens { case conversation, reply, reading, history, tasks, music, preview }
    struct Speech: Equatable {
        let turnID: String
        let text: String
        let hasImage: Bool
        var running: Bool
        let speed: Double

        var readingTime: Double {
            // Compact text has a bounded viewport. Long replies can be read in full on demand.
            max(hasImage ? 6 : 0, (1.6 + Double(min(text.count, 150)) * 0.07) / max(0.5, speed))
        }
    }
    @Published private(set) var visible = false
    @Published private(set) var pinned = false
    @Published private(set) var dragging = false
    @Published private(set) var lens = Lens.conversation
    @Published private(set) var revision:UInt64 = 0
    var reading:Bool { lens == .reading }
    var composing:Bool { lens == .conversation }
    var inline:Bool { lens == .conversation || lens == .reply }
    @Published private(set) var pointerHolding = false
    @Published private(set) var contentSize = CGSize(width:152,height:100)
    @Published private(set) var drawnSize = CGSize(width:152,height:100)
    @Published private(set) var bodyWidth: CGFloat = 40
    @Published private(set) var tailX: CGFloat = 76
    @Published private(set) var tailOnTop = false
    @Published private(set) var maximumHeight: CGFloat = 420
    @Published private(set) var attached = true
    @Published private(set) var arrival = ClawdSurfaceArrivalEvent()
    @Published private(set) var speech: Speech?
    @Published var dismissedTaskDeliveries = Set<String>()
    var retained = false { didSet { if retained != oldValue { scheduleCollapse() } } }
    @Published private var menus = Set<String>()
    var menuOpen:Bool { !menus.isEmpty }
    var onShow: ((Bool) -> Void)?
    var onRequestEditorFocus: (() -> Void)?
    var onWillCollapse: (() -> Void)?
    var onWillNavigate: (() -> Void)?
    var onCollapse: (() -> Void)?
    var sound: ((ClawdSoundCue) -> Void)?
    private var lastHoverSound = -Double.infinity
    var capture: (() -> Void)?
    private var panelHovered = false
    private var actorMoving = false
    private var replyBusy = false
    private var expiry: Task<Void, Never>?
    private var expiryStartedAt: TimeInterval?
    private let pointerHold=ClawdCoopanionBubbleHold()
    private var waitingSpeech: [Speech] = []
    private var submittedAfter: String?
    private var remainingSpeechTime: Double = 0
    private var lastInteraction=Date.now
    private var lastPointer=CGPoint.zero
    func touch() { lastInteraction = .now }
    func navigate(_ destination:Lens) {
        guard lens != destination else { return }
        onWillNavigate?();menus.removeAll()
        touch();pauseExpiry();revision &+= 1;lens=destination
        if destination != .reply { pinned=true }
    }
    func setDragging(_ value:Bool) {
        guard dragging != value else { return }
        dragging=value;touch();scheduleCollapse()
    }
    func setActorMoving(_ value: Bool) {
        guard actorMoving != value else { return }
        actorMoving = value
        scheduleCollapse()
    }
    func setMenu(_ id:String,open:Bool) {
        if open { guard visible else { return };menus.insert(id);scheduleCollapse() }
        else if menus.remove(id) != nil { scheduleCollapse() }
    }
    func conversationChanged() {
        clearSpeech()
        revision &+= 1
        if lens != .reply { lens = .conversation }
    }
    func advanceIdle(seconds:Double) {
        guard seconds>0,pinned,!retained,!menuOpen,!dragging,!panelHovered,Date.now.timeIntervalSince(lastInteraction)>=seconds else { return }
        pinned=false;scheduleCollapse()
    }
    func show(pin: Bool) {
        touch()
        pauseExpiry()
        let opening = !visible
        if opening { arrival = .init(revision:arrival.revision+1,kind:.input) }
        if opening { revision &+= 1 }
        visible = true
        if opening { pointerHold.open(at:NSEvent.mouseLocation) }
        if pin { pinned = true }
        onShow?(pin)
        if opening { sound?(.pop) }
        scheduleCollapse()
    }
    func controlSound(_ cue:ClawdSoundCue) {
        if cue == .tick { let now=ProcessInfo.processInfo.systemUptime;guard now-lastHoverSound>=0.10 else { return };lastHoverSound=now }
        sound?(cue)
    }
    func showDecision() {
        touch(); pauseExpiry()
        // A live decision can use the controls below the reply. It never needs
        // to change the current bubble into a fresh input or request focus.
        if visible, inline { return }
        if !visible {
            arrival = .init(revision: arrival.revision + 1, kind: .input)
            revision &+= 1
            pointerHold.open(at: NSEvent.mouseLocation)
        }
        visible = true; pinned = true; navigate(.conversation)
        onShow?(false)
    }
    func receiveSpeech(_ incoming: Speech) {
        guard visible, lens == .reply, !incoming.turnID.isEmpty, incoming.turnID != submittedAfter,
              !incoming.text.isEmpty || incoming.hasImage else { return }
        if let speech {
            if incoming.turnID == speech.turnID {
                guard incoming != speech else { return }
                pauseExpiry()
                self.speech = incoming
                remainingSpeechTime = incoming.readingTime
            } else if let queued = waitingSpeech.firstIndex(where: { $0.turnID == incoming.turnID }) {
                waitingSpeech[queued] = incoming
            } else {
                // Pi starts the next turn only after the preceding one
                // has settled. A coalesced update may show only the new turn.
                if let last = waitingSpeech.indices.last { waitingSpeech[last].running = false }
                else if self.speech?.running == true { self.speech?.running = false }
                waitingSpeech.append(incoming)
            }
        } else { startSpeech(incoming) }
        scheduleCollapse()
    }
    func setReplyBusy(_ value: Bool) {
        guard replyBusy != value else { return }
        replyBusy = value
        if !value {
            if speech?.running == true { speech?.running = false }
            for index in waitingSpeech.indices { waitingSpeech[index].running = false }
        }
        scheduleCollapse()
    }
    private func startSpeech(_ incoming: Speech) {
        speech = incoming
        remainingSpeechTime = incoming.readingTime
        arrival = .init(revision:arrival.revision+1,kind:.reply)
        sound?(.pop)
    }
    private func pauseExpiry() {
        expiry?.cancel()
        expiry = nil
        if let started = expiryStartedAt {
            remainingSpeechTime = max(0, remainingSpeechTime - (ProcessInfo.processInfo.systemUptime - started))
        }
        expiryStartedAt = nil
    }
    private func clearSpeech() {
        pauseExpiry()
        speech = nil
        waitingSpeech.removeAll()
        submittedAfter = nil
    }
    func submitted(after turnID: String? = nil) {
        navigate(.reply)
        pinned = false
        clearSpeech()
        submittedAfter = turnID
        scheduleCollapse()
    }
    func pin() { if !pinned { show(pin: true) } }
    func observeCursor(_ point:CGPoint,in rect:CGRect) {
        guard visible else { return }
        if point != lastPointer,rect.contains(point) { touch() };lastPointer=point
        let held=pointerHold.containsEntry(point,in:rect)
        if pointerHolding != held { pointerHolding=held }
        if panelHovered != held {
            panelHovered=held
            scheduleCollapse()
        }
    }
    func collapse() {
        clearSpeech()
        // End native editing while this presentation still owns its draft.
        if visible { onWillCollapse?() }
        revision &+= 1;visible = false; pinned = false; panelHovered = false;pointerHolding=false;menus.removeAll(); onCollapse?()
    }
    func suspend() { clearSpeech();revision &+= 1; visible = false; panelHovered = false;pointerHolding=false;menus.removeAll() }
    func back() {
        if !inline { navigate(.conversation);show(pin:true) }
        else { collapse() }
    }
    func measure(_ size: CGSize) {
        guard size.width.isFinite,size.height.isFinite,size.width>60,size.height>20 else { return }
        let value=CGSize(width:size.width.rounded(),height:min(maximumHeight,max(54,size.height.rounded())))
        if contentSize != value { contentSize=value }
    }
    func geometry(width:CGFloat,tail:CGFloat,onTop:Bool,maximumHeight:CGFloat) {
        if bodyWidth != width { bodyWidth=width }
        if abs(tailX-tail)>0.5 { tailX=tail }
        if tailOnTop != onTop { tailOnTop=onTop }
        if self.maximumHeight != maximumHeight { self.maximumHeight=maximumHeight }
    }
    func attachment(_ value:Bool) { if attached != value { attached=value } }
    func draw(_ size:CGSize) { if drawnSize != size { drawnSize=size } }
    private func scheduleCollapse() {
        pauseExpiry()
        guard visible, !pinned, !retained, !menuOpen, !dragging, !actorMoving, !panelHovered, speech?.running != true else { return }
        let isSpeech = lens == .reply && speech != nil
        if lens == .reply, replyBusy, waitingSpeech.isEmpty, !isSpeech || remainingSpeechTime == 0 { return }
        let delay = isSpeech ? remainingSpeechTime : composing ? 0.8 : 2
        if isSpeech { expiryStartedAt = ProcessInfo.processInfo.systemUptime }
        let owner=revision
        expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self,visible,revision == owner,!pinned,!retained,!menuOpen,!dragging,!actorMoving,!panelHovered else { return }
            expiry = nil
            expiryStartedAt = nil
            if isSpeech, !waitingSpeech.isEmpty {
                startSpeech(waitingSpeech.removeFirst())
                scheduleCollapse()
            } else if isSpeech && replyBusy { remainingSpeechTime = 0 }
            else { collapse() }
        }
    }
    static func frame(anchor: CGRect, screen: CGRect, size: CGSize = CGSize(width: 152, height: 100)) -> CGRect {
        let width = min(size.width, screen.width - 16), height = min(size.height, screen.height - 16)
        let x = min(max(anchor.midX - width / 2, screen.minX + 8), screen.maxX - width - 8)
        let above = anchor.maxY + 10
        let y = above + height <= screen.maxY - 8 ? above : anchor.minY - height - 10 >= screen.minY + 8 ? anchor.minY - height - 10 : min(max(anchor.midY - height / 2, screen.minY + 8), screen.maxY - height - 8)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
