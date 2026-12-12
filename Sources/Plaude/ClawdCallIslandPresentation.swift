import AppKit
import Combine

/// Window-local presentation only. Capture, requests, drafts and call lifetime
/// stay with AppStore/ClawdCallController; switching surfaces changes none of them.
@MainActor final class ClawdCallIslandPresentation: ObservableObject {
    enum Mode { case companion, conversation, island, camera }
    var preferredConversation = Mode.conversation
    enum Tray: CaseIterable { case actions, sharing, music, tasks, approval }
    struct Caption: Equatable {
        let text: String
        let input: Bool
        var settled=true
        var messageID:UInt64=0
    }
    @Published private(set) var mode = Mode.conversation
    @Published private(set) var liveStageLifetime: String?
    func setLiveStage(_ lifetime: String?) { liveStageLifetime = lifetime }
    @Published private(set) var liveStageSharingRequest = 0
    func openLiveStageSharing() { liveStageSharingRequest += 1 }
    @Published var liveStageMusic = false
    @Published var liveStageCompactDrawer = false
    @Published private(set) var edge = ClawdCallIslandPlacement.Edge.top
    @Published private(set) var sideHoverHeight=ClawdCallSideIslandLayout.hoverHeight
    @Published private(set) var topExpandedWidth=ClawdCallIslandLayout.expandedWidth
    @Published private(set) var sideCharacterY:CGFloat?
    func projectSideCharacter(_ y:CGFloat?) { if sideCharacterY != y { sideCharacterY=y } }
    func setEdge(_ value: ClawdCallIslandPlacement.Edge,sideHoverHeight:CGFloat=ClawdCallSideIslandLayout.hoverHeight,topExpandedWidth:CGFloat=ClawdCallIslandLayout.expandedWidth) {
        if edge != value { edge=value }
        if self.sideHoverHeight != sideHoverHeight { self.sideHoverHeight=sideHoverHeight }
        if self.topExpandedWidth != topExpandedWidth { self.topExpandedWidth=topExpandedWidth }
    }
    @Published var phonePins = Set<String>()
    @Published private(set) var expanded = false
    @Published private(set) var tray: Tray? {
        didSet { if oldValue == .sharing, tray != .sharing { onSharingTrayDismissed?() } }
    }
    @Published private(set) var measuredTrayHeight: CGFloat?
    @Published private(set) var caption: Caption?
    @Published private(set) var inputSignal=false
    @Published private(set) var measuredCaptionHeight=ClawdCallIslandLayout.captionHeight
    var hasCaptionLine:Bool { caption != nil || inputSignal }
    func measureCaption(_ height:CGFloat) {
        guard height.isFinite else { return }
        let value=min(ClawdCallIslandLayout.maximumCaptionHeight,max(ClawdCallIslandLayout.captionHeight,ceil(height)))
        if measuredCaptionHeight != value { measuredCaptionHeight=value }
    }
    var readableCaption:Caption? { captionContent }
    private var captionContent: Caption?
    private var captionExpired=false
    private var captionExpiry: Task<Void,Never>?
    private var trayMeasurements: [Tray: CGFloat] = [:]
    private var approvalID:String?
    @Published private(set) var permissionCollapsed=false
    var hasCollapsedPermission:Bool { approvalID != nil && permissionCollapsed }
    func setPermissionVisible(_ visible:Bool) {
        if permissionCollapsed == visible { permissionCollapsed = !visible }
    }
    func decisionChanged(_ id:String?) {
        guard approvalID != id else { return }
        approvalID=id
        permissionCollapsed=false
        guard mode == .island else { return }
        if id != nil {
            collapse?.cancel();collapse=nil;tray = .approval;expanded=true
            measuredTrayHeight=trayMeasurements[.approval]
        } else if tray == .approval { dismiss() }
    }
    @Published private(set) var sharing = false
    private var hovered = false
    private var flyoutHovered = false
    private var dragging = false
    private var collapse: Task<Void, Never>?
    var requestKey: (() -> Void)?
    var didReturnToConversation: (() -> Void)?
    var onSharingTrayDismissed: (() -> Void)?
    var prepareIsland: (() -> Void)?
    var registerSideAnchor: ((Tray,NSView) -> Void)?
    var beginDrag: ((CGPoint) -> Void)?
    var updateDrag: ((CGPoint) -> Void)?
    var endDrag: ((CGPoint) -> Void)?
    func activateCharacter() { toggle(edge != .top && approvalID != nil ? .approval:.actions) }

    func updateCaption(_ content: ClawdCallPresentation.Content, busy: Bool,messageID:UInt64=0,receiving:Bool=false) {
        let next: Caption?
        switch content {
        case .recognizing(let text): next = text.isEmpty ? nil:Caption(text:text,input:true,settled:false,messageID:messageID)
        case .recognized(let text): next = text.isEmpty ? nil:Caption(text:text,input:true,messageID:messageID)
        case .reply(let text): next = text.isEmpty ? nil:Caption(text:text,input:false,messageID:messageID)
        default: next=nil
        }
        let signal=receiving && next == nil
        if inputSignal != signal { inputSignal=signal }
        if next != captionContent {
            captionExpiry?.cancel();captionExpiry=nil;captionExpired=false;captionContent=next
        }
        guard let next else { if caption != nil { caption=nil };return }
        if !captionExpired,caption != next { caption=next }
        if busy || edge != .top && tray == .actions { captionExpiry?.cancel();captionExpiry=nil }
        else if captionExpiry == nil,!captionExpired {
            // Only completed text gets a reading deadline. Streaming words are
            // displayed immediately using the call's existing projection.
            let duration=max(3,ClawdCallPresentation.readingTime(next.text))
            captionExpiry=Task { @MainActor [weak self] in
                do { try await Task.sleep(for:.seconds(duration)) } catch { return }
                guard let self,self.captionContent == next else { return }
                self.captionExpired=true;self.caption=nil;self.captionExpiry=nil
            }
        }
    }

    func sharingChanged(_ value: Bool, keepConversation: Bool = false) {
        guard sharing != value else { return }
        sharing=value
        // Capture changes the content of an existing island, not its current
        // hover, flyout or dock. Only the full phone needs a surface handoff.
        if value, mode != .island, mode != .camera, !keepConversation { showIsland() }
    }
    func showIsland() {
        resetInteraction();prepareIsland?();mode = .island
        if approvalID != nil,!permissionCollapsed { tray = .approval;expanded=true;measuredTrayHeight=trayMeasurements[.approval] }
    }
    func showConversation() { resetInteraction();mode = preferredConversation }
    func showCompanion() { preferredConversation = .companion; resetInteraction();mode = .companion }
    func showVoice() { preferredConversation = .conversation; resetInteraction();mode = .conversation }
    func showCamera() {
        guard mode == .conversation, liveStageLifetime != nil, approvalID == nil else { return }
        resetInteraction();mode = .camera
    }
    func setHovered(_ value: Bool) { setHovered(value,flyout:false) }
    func setHovered(_ value:Bool,flyout:Bool) {
        if flyout { flyoutHovered=value } else { hovered=value }
        collapse?.cancel();collapse=nil
        guard mode == .island,!dragging else { return }
        if hovered || flyoutHovered { expanded=true }
        else if tray == nil {
            // A short exit grace lets the pointer cross into a revealed wing.
            collapse=Task { @MainActor [weak self] in
                do { try await Task.sleep(for:.milliseconds(220)) } catch { return }
                guard let self,!self.hovered,!self.flyoutHovered,self.tray == nil,self.mode == .island else { return }
                self.expanded=false;self.collapse=nil
            }
        }
    }
    func toggle(_ value: Tray) {
        guard mode == .island,!dragging else { return }
        if tray != value { open(value,requestingKey:true); return }
        collapse?.cancel();collapse=nil
        tray = nil
        if approvalID != nil { setPermissionVisible(false) }
        measuredTrayHeight=nil
        expanded=true
        if !hovered && !flyoutHovered { setHovered(false) }
    }
    func open(_ value: Tray, requestingKey: Bool) {
        guard mode == .island,!dragging,tray != value else { return }
        collapse?.cancel();collapse=nil
        tray = value
        if edge != .top,value == .actions {
            captionExpiry?.cancel();captionExpiry=nil
        }
        if approvalID != nil { setPermissionVisible(value == .approval) }
        measuredTrayHeight=trayMeasurements[value]
        expanded=true
        if requestingKey { requestKey?() }
    }
    func dismiss() {
        if tray == .approval { setPermissionVisible(false) }
        collapse?.cancel();collapse=nil;tray=nil;measuredTrayHeight=nil
        expanded=hovered || flyoutHovered
    }
    func measureTray(_ height: CGFloat, for value: Tray) {
        guard height.isFinite,height>0 else { return }
        let height=ceil(height)
        trayMeasurements[value]=height
        if tray == value,measuredTrayHeight != height { measuredTrayHeight=height }
    }
    func setDragging(_ value: Bool) {
        if tray == .approval { setPermissionVisible(false) }
        resetInteraction();dragging=value
    }
    private func resetInteraction() {
        collapse?.cancel();collapse=nil;hovered=false;flyoutHovered=false;dragging=false;expanded=false;tray=nil;measuredTrayHeight=nil
    }
}

enum ClawdCallIslandLayout {
    static let barHeight: CGFloat = 48
    static let margin: CGFloat = 6
    static let collapsedWidth: CGFloat = 168
    static let permissionWidth:CGFloat=192
    static let expandedWidth: CGFloat = 356
    static let sharingExpandedWidth: CGFloat = 300
    static let characterWidth: CGFloat = 76
    static let captionWidth: CGFloat = 284
    static let captionHeight: CGFloat = 28
    static let maximumCaptionHeight:CGFloat=68
    static func expandedWidth(screenWidth:CGFloat,compactSharing:Bool=false)->CGFloat {
        min(compactSharing ? sharingExpandedWidth:expandedWidth,max(120,screenWidth-16))
    }
    /// Native window motion can be constrained by a narrow display. Reveal
    /// against the same final width as layout, rather than an unreachable 356pt.
    /// The separate expanded flag owns visibility when no width change fits.
    static func wingReveal(outerWidth:CGFloat,collapsedWidth:CGFloat,expandedWidth:CGFloat,reduced:Bool)->Double {
        guard !reduced else { return 1 }
        let end=max(0,expandedWidth),start=min(end,max(0,collapsedWidth))
        guard end>start else { return 1 }
        return Double(min(1,max(0,(outerWidth-start)/(end-start))))
    }
    static func trayHeight(_ tray: ClawdCallIslandPresentation.Tray?) -> CGFloat {
        switch tray { case .actions: 120;case .sharing: 62;case .music: 198;case .tasks: 242;case .approval:56;case nil: 0 }
    }
    static func frame(screen: CGRect, expanded: Bool, tray: ClawdCallIslandPresentation.Tray?, measuredHeight: CGFloat? = nil, horizontal: CGFloat = 0.5, caption: Bool = false,permission:Bool=false,captionHeight:CGFloat?=nil,compactSharing:Bool=false) -> CGRect {
        let availableWidth=Self.expandedWidth(screenWidth:screen.width,compactSharing:compactSharing)
        let width=expanded || tray != nil ? availableWidth:min(caption ? captionWidth:permission ? permissionWidth:collapsedWidth,availableWidth)
        let captionInset=caption ? min(maximumCaptionHeight,max(Self.captionHeight,captionHeight ?? Self.captionHeight)):0
        let height=min(barHeight+margin*2+captionInset+(tray == nil ? 0:(measuredHeight ?? trayHeight(tray))),max(barHeight+margin*2,screen.height-16))
        // Reserve the expanded width so hovering cannot shove the character
        // sideways when a manually positioned bar is close to a display edge.
        let inset=min(expandedWidth,screen.width-16)/2+8
        let center=min(max(screen.minX+screen.width*horizontal,screen.minX+inset),screen.maxX-inset)
        return CGRect(x:center-width/2,y:screen.maxY-4-height,width:width,height:height)
    }
    static func restored(_ frame: CGRect, screen: CGRect) -> CGRect {
        let size=CGSize(width:min(max(320,frame.width),screen.width),height:min(max(360,frame.height),screen.height))
        return CGRect(x:min(max(frame.minX,screen.minX),screen.maxX-size.width),y:min(max(frame.minY,screen.minY),screen.maxY-size.height),width:size.width,height:size.height)
    }
}
