import AppKit
import SwiftUI
import Combine
import PiKit

@MainActor final class DesktopClawdController: NSObject, ObservableObject, NSMenuDelegate {
    let store: AppStore
    let preferences: InterfacePreferences
    let voice: VoiceInput
    private var voiceTarget: String?
    private var voicePrefix = ""
    private var dictationEpoch = UUID()
    @Published private(set) var conversations: [ClawdConversation] = []
    @Published private(set) var phase = DesktopClawdPhase.idle
    @Published private(set) var shortcutAvailable = true
    @Published var quickDraft = "" { didSet { drafts[quickTarget] = quickDraft } }
    @Published var quickError: String?
    @Published private(set) var quickPlaceholder=""
    private var quickCopyLocale=""
    @Published private(set) var quickTarget = ClawdConversation.newChatID
    @Published private(set) var quickSubmitting = false
    private var quickMode = WorkspaceMode.chat
    private var drafts: [String: String] = [:]
    private let panel: ClawdDesktopPanel
    private let pet: ClawdDesktopHitView
    private let performance: ClawdPerformanceDirector
    private var surface: ClawdBubbleWindow { performance.bubble }
    var surfaceModel: ClawdBubbleModel { surface.model }
    var companionPresentation: ClawdCompanionPresentation { callWindow.companion }
    private var replyTarget: String?
    private var conversationMenuPresented=false
    private var statusItem: NSStatusItem?
    private var shortcuts: ClawdGlobalShortcuts?
    private var preferencesObserver: AnyCancellable?
    private var storeObserver: AnyCancellable?
    private var voicePhaseObserver:AnyCancellable?
    private var wasListening=false
    @Published private(set) var inCall = false
    private let callVoice: VoiceInput?
    private let companionVoice: VoiceInput?
    lazy var callController = ClawdCallController(store:store,preferences:preferences,voice:callVoice,companionVoice:companionVoice)
    private let observeCompanionClicks: (@escaping (NSEvent) -> Void) -> Any?
    private lazy var callWindow = ClawdCallWindow(controller:callController,observeGlobalClicks:observeCompanionClicks)
    private lazy var hoverTools = ClawdHoverTools()
    private let regionCapture = ClawdRegionCapture()
    private var callAnnotationCaptureID: UUID?
    private var regionProgressObserver: AnyCancellable?
    private var selectionCallReady = false
    private lazy var desktopObservation = ClawdDesktopObservation(token:store.companionControlToken)
    private lazy var wakeListener = ClawdWakeListener(preferences: preferences)
    private lazy var selectionMonitor = ClawdSelectionMonitor(store: store, preferences: preferences, blocked: { [weak self] in
        guard let self else { return true }
        if self.suspended || self.regionCapture.active || NSApp.modalWindow != nil { return true }
        if self.callController.voiceCall { return self.callController.phase != .connected || self.callController.hasPendingDecision }
        return self.callController.busy || self.store.companionTranslations.contains(where: \.running)
    }, showCompanion: { [weak self] in self?.showCompanion() })
    private var voicePermissionObserver: AnyCancellable?
    private var needsProjection = true
    private var storeRefreshQueued = false
    private var projectionExpiresAt = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var attachmentTimer: Timer?
    private var walkTimer: Timer?
    private var landingTimer: Timer?
    private var pendingDockLanding: (origin: CGPoint, velocity: CGPoint)?
    private struct DockLanding {
        let origin: CGPoint  // Relative to the parent, so moving windows carry the flight.
        let motion: ClawdDockLanding
        let since: Date
        var impacted = false
    }
    private var dockLanding: DockLanding?
    private var carryMotion:ClawdCoopanionMotion?
    private var flightMotion:ClawdCoopanionMotion?
    private var carryFrame:ClawdCoopanionMotion.Frame?
    private var dragTimer:Timer?
    private var dragOrigin:CGPoint?
    private var physicsAt=0.0
    private let interactivePhysics = ClawdInteractivePhysics()
    private var interactivePhysicsTimer: Timer?
    private var interactivePhysicsAt = 0.0
    private var pokeCombo = 0
    private var lastPokeAt = Date.distantPast
    private var lastFlightVelocity = CGPoint.zero
    private var hasFlightVelocity = false
    private var poseSounds=ClawdPoseSoundClock()
    private var idleRotation = ClawdIdleRotation()
    private var idlePoses: [ClawdIdleRoutine.Pose] = []
    private var idlePoseDuration: TimeInterval?
    private var strokeDistance: CGFloat = 0
    private var petAgainAt = Date.distantPast
    private var dockTimer: Timer?
    private weak var dockView: NSView?
    private var dockRole = ClawdRole.assistant
    private var desktopCharacter: CompanionCallCharacter?
    private var dockMischievous = false
    private var dockMirrored = false
    private var dockReady: (() -> Void)?
    private var lastDockFrame = CGRect.zero
    private var wasDetached = false
    private var awaitingDockUntil = Date.distantPast
    private var rows: [ClawdConversation] = []
    private var allActivities: [DesktopClawdActivity] = []
    private var phaseSince = Date.now
    private var lastMouse = NSEvent.mouseLocation
    private var mouseStillSince = Date.now
    private var idleSince = Date.now
    private var nextRoam = Date.now.addingTimeInterval(8)
    private var nextIdleAnimation = Date.now.addingTimeInterval(20)
    private var override: (asset: String, until: Date)?
    private var currentAsset = ""
    private var readyAsset = ""
    private var walk: ClawdCoopanionMotion?
    private var desktopAction: ClawdDesktopAction?
    private var desktopActionOrigin: CGPoint?
    private var desktopActionUntil = Date.distantPast
    private var desktopActionTimer: Timer?
    private var desktopActionSpring: ClawdCallIslandSpring?
    private var desktopActionReturning = false
    private var walkHeadingLeft = false
    private var dragging = false
    private var hovered = false
    private var statusMenuOpen = false
    private var menuOpen: Bool { statusMenuOpen || surface.isMenuPresented }
    private var suspended = false
    private var configuredMini = false
    private var configuredScale = 1.0
    private var drawnScale = 1.0
    private var sizeTimer:Timer?
    private lazy var sizeSpring=ClawdCoopanionSizeSpring(drawnScale)
    private var normalOrigin: CGPoint?
    private var lastSavedOrigin: CGPoint?
    private var primaryWindow: NSWindow?
    private var lastExternalApplication: pid_t?
    private let theme = ClawdAssets.theme
    private let defaults: UserDefaults
    private let pointerLocation: () -> CGPoint

    init(store: AppStore, preferences: InterfacePreferences, defaults: UserDefaults = .standard, voice: VoiceInput? = nil, callVoice: VoiceInput? = nil, companionVoice: VoiceInput? = nil, pointerLocation: @escaping () -> CGPoint = { NSEvent.mouseLocation }, observeCompanionClicks: @escaping (@escaping (NSEvent) -> Void) -> Any? = { NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown],handler:$0) }) {
        self.observeCompanionClicks = observeCompanionClicks
        self.store = store; self.preferences = preferences; self.defaults = defaults
        self.callVoice=callVoice
        self.companionVoice=companionVoice
        self.pointerLocation=pointerLocation
        self.voice = voice ?? VoiceInput()
        self.desktopCharacter = defaults.string(forKey: "desktopClawdCharacter").flatMap(CompanionCallCharacter.init(rawValue:))
        pet = ClawdDesktopHitView(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        panel = ClawdDesktopPanel(contentRect: pet.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        performance = ClawdPerformanceDirector(store: store, preferences: preferences)
        super.init()
        pet.artwork.setCharacter(desktopCharacter)
        performance.setCharacter(desktopCharacter)
        callController.syncDesktopCharacter(desktopCharacter)
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() { lastExternalApplication = pid }
        callController.onActivity = { [weak self] in
            guard let self else { return }
            if let identity = self.callAnnotationCaptureID, self.callController.screenAnnotationIdentity != identity {
                self.callAnnotationCaptureID = nil; self.regionCapture.cancel()
            }
            self.callWindow.synchronizePresentation()
            let suppressed = self.callController.voiceCall || self.callController.active && self.callController.screenShare.sharing
            let changed = self.inCall != suppressed
            self.inCall=suppressed
            let selectionReady = self.callController.voiceCall && self.callController.phase == .connected && !self.callController.hasPendingDecision
            if self.selectionCallReady != selectionReady {
                self.selectionCallReady = selectionReady
                self.selectionMonitor.configure()
            }
            self.store.companionInCall=self.callController.voiceCall
            if changed {
                self.selectionMonitor.dismiss()
                self.selectionMonitor.configure()
                self.statusItem?.menu=self.makeMenu()
                if self.inCall {
                    self.wakeListener.stop();self.regionCapture.cancel()
                    if let editor=self.surface.firstResponder as? ComposerTextView { self.quickDraft=editor.string }
                    self.cancelQuickDictation(restore:true);self.stopWalk();self.cancelIdleRoutine()
                    self.store.cancelClawdMischief();self.performance.endDialogue();self.hideDock()
                } else { self.configure() }
                self.store.clawdInteractionHeld=self.inCall || self.surface.hasInteraction || self.menuOpen
            }
            self.tick()
        }
        callController.tasks.onOpenMainWindow = { [weak self] in self?.showMainWindow() }
        callWindow.onOpenMain = { [weak self] in
            guard let self else { return }
            if let session=self.callController.session { Task { await self.store.revealCompanionConversation(session); self.showMainWindow() } }
            else { self.showMainWindow() }
        }
        callWindow.onVisibilityChanged = { [weak self] in self?.needsProjection = true; self?.tick() }
        callWindow.onCompanionWillCollapse = { [weak self] in self?.dismissCompanionMenus() }
        callWindow.companion.sound = { [weak self] cue in
            guard let self else { return }
            self.performance.prepareInteractionAudio(visible:self.panel.isVisible && !self.inCall)
            self.performance.cue(cue)
        }
        hoverTools.sound = { [weak self] cue in self?.callWindow.companion.controlSound(cue) }
        hoverTools.perform = { [weak self] id in
            guard let self,self.presentation == .desktop,!self.inCall,!self.dragging else { return }
            switch id {
            case "chat":self.showCompanion()
            case "dictation":self.beginCompanionDictation(.button)
            case "voice":self.showCall()
            case "character":self.showDesktopCharacterMenu()
            case "capture":self.callWindow.companion.capture?()
            case "history":self.showCompanion();self.callWindow.companion.navigate(.history)
            case "sound":self.preferences.clawdSounds.toggle()
            case "main":self.showMainWindow()
            default:break
            }
        }
        callWindow.companion.capture = { [weak self] in
            guard let self,!self.callController.busy else { return }
            self.selectionMonitor.dismiss()
            self.regionCapture.skin = .active(mode: self.store.mode, provider: self.store.codeProvider)
            let profile = self.store.profile, session = self.store.companionInputSessionID
            self.regionCapture.start(frontPID: self.lastExternalApplication, destinationIsCurrent: { [weak self] in
                self?.store.profile == profile && self?.store.companionInputSessionID == session
            })
        }
        callController.startScreenAnnotation = { [weak self] in self?.startCallAnnotationCapture() }
        callController.cancelScreenAnnotationCapture = { [weak self] in
            guard let self, self.callAnnotationCaptureID != nil else { return }
            self.callAnnotationCaptureID = nil; self.regionCapture.cancel()
        }
        regionCapture.onCancel = { [weak self] in self?.callController.cancelScreenAnnotation() }
        regionCapture.onChange = { [weak self] in self?.selectionMonitor.queueConfiguration() }
        regionCapture.onWillCommit = { [weak self] in
            guard let self, self.callAnnotationCaptureID != nil else { return }
            await self.callController.finishScreenAnnotationSpeech()
        }
        regionProgressObserver = regionCapture.$working.removeDuplicates().sink { [weak self] working in
            guard let self, let identity = self.callAnnotationCaptureID else { return }
            self.callController.setScreenAnnotationSaving(working,captureID:identity)
        }
        selectionMonitor.contextLifetime = { [weak self] in
            guard let self, self.callController.voiceCall else { return nil }
            return self.callController.lifetime
        }
        selectionMonitor.canBeginLasso = { [weak self] in
            guard let self, !self.regionCapture.active, !self.suspended else { return false }
            if self.callController.voiceCall { return self.callController.canAnnotateScreen }
            return !self.callController.busy
        }
        selectionMonitor.onAttach = { [weak self] text in
            guard let self else { return }
            if self.callController.voiceCall {
                if self.callController.quoteScreenSelection(text) { self.callWindow.presentScreenSelection() }
            } else {
                self.showCompanion()
                self.store.companionInput.selection = text
            }
        }
        selectionMonitor.onTranslate = { [weak self] text, language in
            guard let self else { return }
            if self.callController.voiceCall {
                if self.callController.translateScreenSelection(text,language:language) { self.callWindow.presentScreenSelection() }
            } else {
                self.showCompanion()
                self.store.translateCompanion(text,language:language)
            }
        }
        selectionMonitor.onLasso = { [weak self] origin,point,pid,ended in
            guard let self else { return }
            if !self.regionCapture.active {
                guard !self.suspended, !ended else { return }
                if self.callController.voiceCall {
                    self.callController.beginScreenAnnotation(startCapture: { self.startCallAnnotationCapture(frontPID:pid,at:origin) })
                } else if !self.callController.busy {
                    self.selectionMonitor.dismiss()
                    self.regionCapture.skin = .active(mode: self.store.mode, provider: self.store.codeProvider)
                    let profile = self.store.profile,session = self.store.companionInputSessionID
                    self.regionCapture.start(frontPID:pid,at:origin,destinationIsCurrent:{ [weak self] in self?.store.profile == profile && self?.store.companionInputSessionID == session })
                }
            }
            self.regionCapture.continueStroke(at:point,ended:ended)
        }
        selectionMonitor.onLassoCancel = { [weak self] in self?.regionCapture.cancelExternalStroke() }
        callController.captureContext = { [weak self] in
            guard let self else { throw CancellationError() }
            return try await ClawdDesktopObservation.capture(pid:self.lastExternalApplication)
        }
        callWindow.isDesktopObservationCloaked = { [weak self] window in
            self?.desktopObservation.isCloaked(window) ?? false
        }
        desktopObservation.windows = { NSApp.windows }
        desktopObservation.accepts = { [weak self] event in
            guard let self else { return false }
            return self.callController.active && event["lifetime"].string == self.callController.lifetime && event["sessionID"].string == self.callController.session && event["inputRevision"].integer == Int(self.callController.controlRevision)
        }
        desktopObservation.applyWardrobe = { [weak self] event in
            guard let self else { return ("stale", nil) }
            return self.callController.applyVoiceOutfit(event)
        }
        desktopObservation.showFrame = { [weak self] in self?.store.companionConfiguration["observationFrame"] != .bool(false) }
        desktopObservation.accentSkin = { [weak self] in
            guard let self else { return .plaude }
            return .active(mode: self.store.mode, provider: self.store.codeProvider)
        }
        desktopObservation.onPointer = { [weak self] in self?.followDesktopAction($0) }
        desktopObservation.mouseEventsOnRestore = { [weak self] window,previous in
            guard let self,window === self.panel else { return previous }
            if self.desktopAction != nil || self.presentation == .hidden { return true }
            guard self.presentation == .desktop else { return previous }
            let local=self.pet.convert(self.panel.convertPoint(fromScreen:self.pointerLocation()),from:nil)
            return !self.hitRect(asset:self.readyAsset.isEmpty ? self.currentAsset:self.readyAsset).contains(local) && !self.dragging && !self.surface.isComposing && !self.menuOpen
        }
        regionCapture.onImage = { [weak self] url, metadata in
            guard let self else { throw CancellationError() }
            if self.callAnnotationCaptureID != nil {
                try self.callController.acceptScreenAnnotation(url, metadata:metadata)
                self.callAnnotationCaptureID = nil
                self.callWindow.presentScreenSelection()
            } else {
                try self.store.addCompanionAttachments([url]);self.store.companionInput.observation=metadata;self.store.companionInput.observationFile=url; self.showCompanion()
            }
        }
        regionCapture.onImageTranslation = { [weak self] url in
            guard let self else { return }; self.showCompanion()
            self.store.translateCompanionImage(url, language:self.preferences.companionTranslationLanguage)
        }
        preferences.requestCompanionSelectionAccess = { [weak self] in self?.selectionMonitor.requestAccess() }
        preferences.revealCompanionSettings = { [weak self] in self?.showMainWindow() }
        wakeListener.onWake = { [weak self] in
            guard let self else { return }
            self.showCallForWake()
            self.callController.wakeReply(self.preferences.companionWakeReply)
        }
        callController.onDismissVoice = { [weak self] in
            self?.callWindow.companion.collapse()
        }
        store.openCallTaskInMainWindow = { [weak self] task in self?.callController.tasks.open(task) }
        refreshQuickCopy()
        lastMouse=pointerLocation();lastMouseSample=lastMouse
        performance.onSpeechPulse = { [weak self] in self?.pet.artwork.pulse() }
        callController.onSpeechPulse = { [weak self] in self?.pet.artwork.pulse() }
        performance.onThoughtPop = { [weak self] in
            guard let self,self.presentation == .desktop else { return }
            self.play("clawd-dizzy.svg",seconds:self.theme.seconds("autoReturn","dizzy",fallback:6));self.nextIdleAnimation = .now.addingTimeInterval(10);self.tick()
        }
        performance.onOpenConversation = { [weak self] session in
            guard let self else { return }
            Task { await self.store.revealCompanionConversation(session); self.showMainWindow() }
        }
        surface.onInteractionChange = { [weak self] in self?.quickChatDidClose() }
        preferences.previewDesktopClawdSound = { [weak self] in self?.performance.preview() }
        preferences.startClawdCall = { [weak self] in self?.showCall() }
        preferences.startComposerCall = { [weak self] in
            guard let self else { return }
            self.showCall(session:self.store.sessionID)
        }
        preferences.resetDesktopClawdPosition = { [weak self] in self?.resetPosition() }
        preferences.clawdDockAnchorChanged = { [weak self] view, role, mischievous, mirrored, ready in self?.updateDock(view, role: role, mischievous: mischievous, mirrored: mirrored, ready: ready) }
        primaryWindow = NSApp.windows.first { !($0 is NSPanel) && $0.canBecomeMain }
        primaryWindow?.isReleasedWhenClosed = false
        panel.identifier = NSUserInterfaceItemIdentifier("PlaudeDesktopClawd")
        panel.title = "Clawd"; panel.contentView = pet; panel.backgroundColor = .clear
        panel.isOpaque = false; panel.hasShadow = false; panel.hidesOnDeactivate = false
        panel.level = .floating; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isExcludedFromWindowsMenu = true; panel.isMovableByWindowBackground = false
        panel.animationBehavior = .none; panel.ignoresMouseEvents = true
        if let origin = defaults.array(forKey: "desktopClawdPosition") as? [Double], origin.count == 2, origin.allSatisfy(\.isFinite) {
            panel.setFrameOrigin(CGPoint(x: origin[0], y: origin[1]))
        } else if let screen = NSScreen.main {
            panel.setFrameOrigin(CGPoint(x: screen.visibleFrame.maxX - 280, y: screen.visibleFrame.minY + 36))
        }
        pet.onPressDown = { [weak self] in
            guard let self, self.presentation == .desktop else { return }
            self.performance.prepareInteractionAudio(visible: self.panel.isVisible && !self.inCall)
            self.performance.cue(.petTouch)
        }
        pet.onClick = { [weak self] left in
            guard let self, self.presentation == .desktop else { return }
            let now = Date.now
            self.pokeCombo = now.timeIntervalSince(self.lastPokeAt) <= 0.9 ? min(3, self.pokeCombo + 1) : 1
            self.lastPokeAt = now
            self.performance.prepareInteractionAudio(visible: self.panel.isVisible && !self.inCall)
            if self.pokeCombo >= 2 {
                self.performance.cue(.petHop, value: self.pokeCombo - 2)
            } else {
                self.performance.cue(.poke)
            }
            if !self.reduced {
                self.interactivePhysics.poke(fromLeft: left, combo: self.pokeCombo)
                self.ensureInteractivePhysicsRunning()
            }
            if self.pokeCombo >= 3 {
                self.play("clawd-happy.svg", seconds: 2.0)
                self.performance.cue(.happy)
                self.tick()
            } else {
                self.react(left ? "clickLeft" : "clickRight")
            }
            // Coopanion sends a touch event here. Opening input is an explicit
            // chat command, never a side effect of touching the character.
            if self.surface.isComposing { self.surface.focusEditor(acquireKey:true) }
        }
        pet.onScrollNudge = { [weak self] dx, dy in
            guard let self, self.presentation == .desktop, !self.dragging, self.flightMotion == nil, self.walk == nil else { return }
            self.performance.prepareInteractionAudio(visible: self.panel.isVisible && !self.inCall)
            self.performance.cue(.petNudge)
            guard !self.reduced else { return }
            self.interactivePhysics.nudge(deltaX: dx, deltaY: dy)
            self.ensureInteractivePhysicsRunning()
        }
        pet.onDoubleClick = { [weak self] in
            guard let self, self.presentation == .desktop else { return }
            self.react("double")
            if self.callWindow.companion.visible { self.callWindow.companion.collapse() }
            else { self.showCompanion() }
        }
        pet.onDragStart = { [weak self] in self?.beginDrag() }
        pet.onDrag = { [weak self] origin in self?.drag(to: origin) }
        pet.onDragEnd = { [weak self] in self?.endDrag() }
        pet.onMenu = { [weak self] event in self?.openContextMenu(event) }
        pet.onMotionPointer = { [weak self] type,point,time in
            guard let self,self.presentation != .hidden,!self.inCall,!self.reduced else { return }
            if type == "down" {
                // Catching a flight transfers the same running body and pose.
                self.carryMotion=self.flightMotion ?? ClawdCoopanionMotion(body:self.motionBody,window:self.panel.frame,screen:self.currentScreen)
                self.flightMotion=nil;self.landingTimer?.invalidate();self.landingTimer=nil
                self.physicsAt=time
            }
            let screen=self.screens.first(where:{$0.contains(point)}) ?? self.currentScreen
            self.carryFrame=self.carryMotion?.pointer(type,at:point,time:time,screen:screen,releaseOrigin:type == "up" ? self.panel.frame.origin:nil)
            if type == "up",!self.dragging { self.carryMotion=nil;self.carryFrame=nil }
        }
        pet.artwork.onReady = { [weak self] asset in
            guard let self else { return }; self.readyAsset = asset
            if self.override?.asset == asset, let duration=self.idlePoseDuration {
                self.override?.until = .now.addingTimeInterval(duration); self.idlePoseDuration=nil
            }
            self.poseSounds.begin(asset,at:ProcessInfo.processInfo.systemUptime)
            if self.presentation == .docked, self.dockRole.assetName + ".svg" == asset { self.dockReady?() }
        }
        pet.artwork.onFailure = { [weak self] failedAsset in
            guard let self else { return }
            if failedAsset == "clawd-mini-crabwalk.svg" { self.stopWalk() }
            if self.override?.asset == failedAsset { self.override=nil; self.cancelIdleRoutine() }
            self.readyAsset = ""; self.currentAsset = ""
            // Keep a known, bundled idle pose visible while WebKit recovers;
            // a failed walk frame must never leave footsteps moving alone.
            self.display("clawd-idle-follow.svg")
        }
        pet.artwork.onBodyFrame = { [weak self] in self?.refreshAttachment() }
        surface.installComposer(ClawdConversationComposer(companion: self, model: surface.model, voice:self.voice))
        surface.model.cancelWaiting = { [weak self] in self?.stopQuickReply() }
        surface.model.toggleDictation = { [weak self] in self?.toggleQuickDictation() }
        surface.model.toggleReplyReading = { [weak self] in self?.toggleReplyReading() }
        let bubbleModel=surface.model
        voicePermissionObserver=self.voice.$requestingPermission.sink { [weak bubbleModel] value in bubbleModel?.voicePermissionPending=value }
        voicePhaseObserver=self.voice.$phase.sink { [weak self] phase in
            guard let self else { return }
            let listening=phase == .listening
            if listening && !self.wasListening { self.performance.cue(.listenStart) }
            if !listening && self.wasListening { self.performance.cue(.listenEnd) }
            self.wasListening=listening
        }
        surface.model.continueDialogue = { [weak self] session in
            guard let self, self.presentation == .desktop, self.surface.isVisible, self.surface.model.content?.session == session,
                  let row=self.store.clawdConversations().first(where: { $0.id == session }) else { return }
            self.selectConversation(row);self.showQuickChat()
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem?.button {
            button.image = ClawdMenuBarArtwork.image ?? NSImage(systemSymbolName: "pawprint", accessibilityDescription: "Clawd")
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.contentTintColor = nil
            button.setAccessibilityLabel(ui("Clawd 桌宠菜单"))
        }
        statusItem?.menu = makeMenu()
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.desktopAction != nil { self.endDesktopAction() }
                self.stopWalk();self.stopLanding();self.cancelDrag();self.fitToScreen();self.savePosition();self.refreshAttachment()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow, window === self.primaryWindow,
                      !self.preferences.desktopClawdDetached else { return }
                self.hideDock()
            }
        })
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspend() }
            })
        }
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != getpid() else { return }
                self?.lastExternalApplication = app.processIdentifier
            }
        })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            })
        }
        preferencesObserver = preferences.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.performance.refreshSoundPreview();self?.configure() }
        }
        storeObserver = store.objectWillChange.sink { [weak self] _ in
            guard let self, !self.storeRefreshQueued else { return }
            self.storeRefreshQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; self.needsProjection = true
                self.storeRefreshQueued = false
                if self.presentation == .hidden { self.store.cancelClawdMischief(); self.stopWalk(); self.hideDock() }
            }
        }
        configure()
    }

    var selectedConversation: ClawdConversation? { quickTarget == ClawdConversation.newChatID ? .newChat : conversations.first { $0.id == quickTarget } }
    var canSubmit: Bool {
        guard !inCall, !quickSubmitting, !voice.active, store.isConnected, !quickDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let row = selectedConversation else { return false }
        return row.permissions.isEmpty && row.question == nil && !row.running
    }
    var statusText: String {
        let key:String = switch phase {
        case .idle, .roam: "陪你待一会儿"
        case .thinking: "正在思考"
        case .working: "正在工作"
        case .juggling: "正在协调子任务"
        case .sweeping: "正在整理上下文"
        case .carrying: "正在准备工作区"
        case .attention: "任务已完成"
        case .notification: "有一件事需要你确认"
        case .error: "任务遇到了问题"
        case .yawning, .dozing: "打个小盹"
        case .collapsing, .sleeping: "睡着了，仍在留意任务"
        case .waking: "醒来啦"
        }
        return ui(key)
    }
    private var reduced: Bool { InterfaceMotion.reduced(mode: preferences.motion, system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
    private var presentation: DesktopClawdPresentation {
        if desktopAction != nil { return .desktop }
        return inCall ? .hidden:configuredPresentation
    }
    private var companionDockAvailable:Bool {
        guard store.clawdAllowed,let window=dockView?.window else { return false }
        return window.isVisible && !window.isMiniaturized && window.isOnActiveSpace && !NSApp.isHidden
    }
    private var configuredPresentation: DesktopClawdPresentation {
        // An explicit little-C interaction always has its actor. Ordinary
        // Chat has no Code dock, so borrow the desktop without changing the
        // user's saved detached/docked preference; collapse restores it.
        if preferences.desktopClawdEnabled,(callWindow.companion.visible || surface.isMenuPresented),!companionDockAvailable { return .desktop }
        return .resolve(enabled: preferences.desktopClawdEnabled, detached: preferences.desktopClawdDetached, codeSurfaceAvailable: store.clawdAllowed, appReady: !store.isStarting)
    }
    private func hideDock() {
        stopInteractivePhysics()
        hoverTools.hide()
        performance.hide(); stopLanding()
        cancelDrag()
        pet.desktopActionsEnabled = false
        dockTimer?.invalidate(); dockTimer = nil
        pet.artwork.setPaused(true)
        panel.parent?.removeChildWindow(panel)
        if panel.isVisible { panel.orderOut(nil) }
        panel.ignoresMouseEvents = true
        // Calls temporarily suppress the same actor. Keep its live dock anchor
        // and preference/position intact so hangup can reattach without a view
        // remount. Real hiding outside a call still releases the anchor.
        if !inCall { dockView = nil; dockReady = nil; dockMischievous = false }
        lastDockFrame = .zero
    }
    private var screens: [CGRect] { NSScreen.screens.map(\.visibleFrame) }
    private var currentScreen: CGRect {
        // Pick by the actual window center; fitted() also handles removed displays.
        return screens.first(where: { $0.contains(CGPoint(x: panel.frame.midX, y: panel.frame.midY)) }) ?? NSScreen.main?.visibleFrame ?? panel.frame
    }

    private func configure() {
        syncSurfaceTheme(activeProviderSkin)
        // User appearance/docking changes outrank a temporary action route.
        // Restore first; configure once more with the new preference/geometry.
        if desktopAction != nil { endDesktopAction();return }
        selectionMonitor.configure()
        statusItem?.menu = makeMenu()
        pet.desktopActionsEnabled = presentation == .desktop
        if presentation != .docked || reduced { store.cancelClawdMischief() }
        guard preferences.desktopClawdEnabled else {
            callWindow.companion.collapse()
            surface.dismissInteraction(); stopWalk(); timer?.invalidate(); timer = nil
            attachmentTimer?.invalidate(); attachmentTimer = nil
            hideDock(); pet.artwork.stop(); currentAsset = ""; readyAsset = ""
            shortcuts?.stop(); shortcuts = nil; return
        }
        let detached = preferences.desktopClawdDetached
        if !detached, wasDetached {
            // The drop may already have attached the actor before this queued
            // preference update. followDock owns parenting; removing it here
            // would interrupt the flight on the very next run-loop turn.
            stopWalk(); override = nil; cancelIdleRoutine()
        }
        if detached, !wasDetached {
            panel.parent?.removeChildWindow(panel)
            dockTimer?.invalidate(); dockTimer = nil
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        }
        wasDetached = detached
        if configuredScale != preferences.desktopClawdScale {
            stopWalk(); stopLanding(); surface.dismissInteraction()
            configuredScale = preferences.desktopClawdScale
            resizeActor(to:configuredScale)
        }
        if detached && configuredMini != preferences.desktopClawdMini {
            stopWalk(); surface.dismissInteraction()
            if preferences.desktopClawdMini { normalOrigin = panel.frame.origin; play("clawd-mini-enter.svg", seconds: 3.2) }
            else if let normalOrigin { panel.setFrameOrigin(normalOrigin); self.normalOrigin = nil; override = nil; cancelIdleRoutine() }
            configuredMini = preferences.desktopClawdMini
        }
        if reduced || !preferences.desktopClawdRoams { stopWalk() }
        if reduced { stopLanding() }
        if detached { if !dragging,flightMotion == nil { fitToScreen() } }
        else { followDock(animate: true) }
        if shortcuts == nil {
            let registration = ClawdGlobalShortcuts()
            registration.onTrigger = { [weak self] id in
                if id == 1 { self?.showCompanion() } else { self?.showMainWindow() }
            }
            registration.onDictation = { [weak self] pressed in
                guard let self else { return }
                if pressed { self.beginCompanionDictation(.shortcut) }
                else { self.callController.companionDictation.finish(.shortcut) }
            }
            shortcuts = registration; shortcutAvailable = registration.available
            preferences.desktopClawdShortcutsAvailable = registration.available
        }
        guard !suspended else { return }
        if timer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            timer.tolerance = 0.025; RunLoop.main.add(timer, forMode: .common); self.timer = timer
        }
        if attachmentTimer == nil {
            let timer = Timer(timeInterval: 1/60, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
                guard let self, self.panel.isVisible, self.surface.isVisible || self.callWindow.companion.visible else { return }
                self.pet.artwork.sampleBodyFrame()
                self.refreshAttachment()
            } }
            timer.tolerance = 0.003; RunLoop.main.add(timer, forMode: .common); attachmentTimer = timer
        }
        // A child belongs to its parent's window order. Raising it regardless
        // also raises the whole main-window group on every preference change.
        if presentation == .desktop, !panel.isVisible { panel.orderFrontRegardless() }
        tick()
    }

    private func tick() {
        callWindow.companion.advanceIdle(seconds:preferences.companionIdleSeconds)
        if Date.now >= store.companionMaintenanceAt {
            store.companionMaintenanceAt = .now.addingTimeInterval(60)
            let protected = callController.active ? [callController.session].compactMap{$0}:[]
            Task { await store.refreshCompanionConfiguration(protecting:protected,maintenance:true) }
        }
        if store.duetVoice != nil, voice.active { cancelQuickDictation() }
        wakeListener.configure(available: store.duetVoice == nil && !suspended && !inCall && preferences.desktopClawdEnabled && !surface.hasInteraction && !callWindow.companion.visible && !callController.busy && !callController.speaking && !store.isDictating && !voice.active && !regionCapture.active && !store.companionTranslations.contains(where: \.running))
        if desktopAction != nil { advanceDesktopAction();return }
        callWindow.companion.setActorMoving(flightMotion != nil || dockLanding != nil || pendingDockLanding != nil)
        if inCall { hideDock();return }
        guard preferences.desktopClawdEnabled, !suspended else { return }
        if quickCopyLocale != store.interfaceLocale { refreshQuickCopy() }
        pet.desktopActionsEnabled = presentation == .desktop
        let now = Date.now, mouse = pointerLocation()
        if mouse != lastMouse { mouseStillSince = now; lastMouse = mouse }
        if primaryWindow == nil { primaryWindow = NSApp.windows.first { !($0 is NSPanel) && $0.canBecomeMain }; primaryWindow?.isReleasedWhenClosed = false }
        if needsProjection || now >= projectionExpiresAt {
            rows = store.clawdConversations(at: now); allActivities = rows.map(\.activity)
            projectionExpiresAt = store.companionNextStateChange ?? .distantFuture; needsProjection = false
            if surface.isComposing || surface.acceptsDialogueReplies || conversations.map(\.id) != rows.map(\.id) { conversations = rows }
            let ids=Set(rows.map(\.id))
            drafts=drafts.filter { $0.key == ClawdConversation.newChatID || ids.contains($0.key) }
            if quickTarget != ClawdConversation.newChatID,!ids.contains(quickTarget) {
                cancelQuickDictation();quickTarget=ClawdConversation.newChatID;quickMode = .chat;surface.selectConversation(nil)
                quickDraft=drafts[ClawdConversation.newChatID] ?? "";quickError=nil
            }
            if let replyTarget,!ids.contains(replyTarget) { self.replyTarget=nil;performance.endDialogue() }
            if conversationMenuPresented,surface.isMenuPresented { surface.updateMenu(conversationActions()) }
        }
        if surface.model.awaitingReply {
            let row=selectedConversation
            if row?.reply.isEmpty == false {
                surface.setAwaitingReply(false)
                if quickDraft.isEmpty { surface.setReplyReading(true) }
            } else if row?.permissions.isEmpty == false || row?.questionRequest != nil || (!quickSubmitting && row?.running != true) {
                surface.setAwaitingReply(false)
            }
        }
        // Docked visibility belongs to Code; a detached pet has its own lifetime.
        guard presentation != .hidden else { stopWalk(); hideDock(); return }
        if presentation == .desktop, !panel.isVisible { panel.orderFrontRegardless() }
        var projectedActivities = allActivities
        if callController.active,callController.medium == .text {
            let phase: DesktopClawdPhase? = switch callController.activity {
            case .thinking,.transcribing: .thinking
            case .working,.typing,.speaking: .working
            case .taskCompleted: .attention
            default: nil
            }
            if let phase { projectedActivities.append(.init(sessionID:callController.session ?? "",phase:phase)) }
        }
        let dominant = DesktopClawdActivity.dominant(projectedActivities)
        var proposed = dominant.phase
        let hasWork = projectedActivities.contains { $0.phase.isBusy || $0.phase == .notification }
        if proposed != .idle { idleSince = now; nextRoam = now.addingTimeInterval(8); nextIdleAnimation = now.addingTimeInterval(20) }
        if hasWork {
            override = nil; cancelIdleRoutine(); stopWalk()
            if dockLanding == nil && pendingDockLanding == nil { stopLanding() }
        }
        let interactive = hovered || hoverTools.held || surface.hasInteraction || callWindow.companion.visible || menuOpen || dragging
        if proposed == .idle, !interactive {
            let idle = now.timeIntervalSince(max(mouseStillSince, idleSince))
            proposed = theme.restingPhase(idleFor: idle)
        }
        if phase.isSleep, proposed == .idle { play("clawd-wake.svg", seconds: theme.seconds("", "wakeDuration", fallback: 1.5)); proposed = .waking }
        if phase == .waking, proposed == .idle, let override, override.until > now { proposed = .waking }
        // Urgent work/decisions bypass the dwell time; ordinary thinking/tool
        // alternation keeps the upstream minimum 1 s to avoid animation flicker.
        if proposed != phase {
            let urgent = proposed == .notification || proposed == .error || phase.isSleep && proposed.isBusy
            let dwell = theme.seconds("minDisplay", phase.rawValue, fallback: 0.001)
            if urgent || hasWork && phase == .attention || now.timeIntervalSince(phaseSince) >= dwell || phase == .roam || phase == .waking {
                phase = proposed; phaseSince = now
            }
        }
        if let value = override, value.until <= now {
            override = nil; idlePoseDuration=nil
            if !idlePoses.isEmpty { playIdlePose(idlePoses.removeFirst()) }
        }
        let bodyFrame = panel.convertToScreen(bodyRect)
        callWindow.anchorCompanion(to: bodyFrame,owner:panel,bodyWidth:pet.bounds.width/3)
        surface.anchor(to: bodyFrame, screen: currentScreen, owner: panel, reduced: reduced, bodyWidth: pet.bounds.width/3)
        var performanceRows = rows.filter { !callController.active || $0.id != callController.session }
        if let session = surface.isComposing ? quickTarget : replyTarget, let target = performanceRows.firstIndex(where: { $0.id == session }), target != 0 { performanceRows.insert(performanceRows.remove(at: target), at: 0) }
        performance.update(rows: performanceRows, dominant: dominant, phase: phase, frame: bodyFrame, screen: currentScreen, owner: panel,
                           visible: panel.isVisible && presentation == .desktop && !callWindow.companion.visible, dragging: dragging, menu: menuOpen,
                           entry: surface.hasInteraction, typing: voice.active || surface.isComposing && !quickDraft.isEmpty || presentation == .docked && (!store.draft.isEmpty || store.isDictating), reduced: reduced, bodyWidth: pet.bounds.width/3)
        let held = surface.hasInteraction || menuOpen || performance.holdsMotion || callWindow.companion.visible
        if store.clawdInteractionHeld != held { store.clawdInteractionHeld = held }
        let canWalk = preferences.desktopClawdDetached && phase == .idle && !hasWork && !interactive && !performance.holdsMotion && landingTimer == nil && !preferences.desktopClawdMini && preferences.desktopClawdRoams && !reduced && override == nil
        if !canWalk { stopWalk() }
        if canWalk, walk == nil, now >= nextRoam {
            if Int.random(in: 0..<10) < 6 { startWalk() }
            else { idleGesture(); nextRoam = now.addingTimeInterval(Double.random(in: 8...14)) }
        }
        if phase == .idle, !hasWork, !interactive, !dockMischievous, !performance.holdsMotion, store.draft.isEmpty, walk == nil, override == nil, now >= nextIdleAnimation {
            idleGesture()
            nextIdleAnimation = now.addingTimeInterval(30)
        }
        let busyCount = allActivities.filter { $0.phase == .working || $0.phase == .juggling }.count
        let subagents = allActivities.reduce(0) { $0 + $1.subagents }
        let mini = preferences.desktopClawdDetached && preferences.desktopClawdMini
        var asset = theme.asset(phase: phase, working: busyCount, subagents: subagents, hint: dominant.phase == phase ? dominant.hint : nil, mini: mini)
        if dragging { asset = "clawd-react-drag.svg" }
        else if flightMotion != nil { asset = carryFrame?.mode == "dizzy" ? "clawd-dizzy.svg":carryFrame?.mode == "air" ? "clawd-react-drag.svg":"clawd-idle-follow.svg" }
        else if walk != nil { asset = "clawd-mini-crabwalk.svg" }
        else if let override { asset = override.asset }
        else if !preferences.desktopClawdDetached, dockMischievous, phase == .idle { asset = dockRole.assetName + ".svg" }
        else if mini, hovered, phase == .idle { asset = "clawd-mini-peek.svg" }
        if presentation == .hidden { hideDock(); return }
        display(asset)
        pet.artwork.setExpression(callController.active && callController.medium == .text ? callController.expression:nil)
        let dueSounds=poseSounds.advance(ProcessInfo.processInfo.systemUptime)
        if panel.isVisible,presentation == .desktop,!voice.active,!surface.hasInteraction,!menuOpen,!hasWork {
            for event in dueSounds { performance.cue(event.cue,value:event.value) }
        }
        let hit = hitRect(asset: readyAsset.isEmpty ? asset : readyAsset)
        let local = pet.convert(panel.convertPoint(fromScreen: mouse), from: nil)
        let inside = hit.contains(local)
        if inside, hovered, !dragging, preferences.desktopClawdDetached, !hasWork, !surface.isComposing, !menuOpen, callWindow.companion.speech == nil {
            let dx = mouse.x - lastMouseSample.x, dy = mouse.y - lastMouseSample.y
            let step = hypot(dx, dy)
            strokeDistance += step
            if step > 4 && !reduced && flightMotion == nil && walk == nil {
                interactivePhysics.stroke(velocityX: dx * 10)
                ensureInteractivePhysicsRunning()
                if step > 14 { performance.cue(.petStroke) }
            }
            if strokeDistance > 108 * preferences.desktopClawdScale, now >= petAgainAt {
                strokeDistance = 0; petAgainAt = now.addingTimeInterval(2.5)
                play("clawd-happy.svg", seconds: 2.5); performance.cue(.purr); performance.react("pet", busy: false)
                if !reduced {
                    interactivePhysics.poke(fromLeft: dx >= 0, combo: 2)
                    ensureInteractivePhysicsRunning()
                }
            }
        } else {
            strokeDistance *= 0.6
            if !reduced && presentation == .desktop && !dragging && flightMotion == nil && walk == nil && !hasWork && !menuOpen && !surface.isComposing && !callWindow.companion.visible {
                interactivePhysics.clearStroke()
                let cx = panel.frame.midX, cy = panel.frame.minY + panel.frame.height * 0.35
                let dx = mouse.x - cx, dy = mouse.y - cy
                let dist = hypot(dx, dy)
                if !inside && dist < 170 {
                    let falloff = max(0, 1 - dist / 170)
                    interactivePhysics.setProximityLean((dx / 170) * 3.4 * falloff)
                    if interactivePhysics.isActive { ensureInteractivePhysicsRunning() }
                } else {
                    interactivePhysics.setProximityLean(0)
                }
            } else {
                interactivePhysics.setProximityLean(0)
            }
        }
        lastMouseSample = mouse
        if inside != hovered {
            hovered = inside
            if inside { stopWalk() }
            if mini, !dragging, !surface.isComposing { fitToScreen(animate: !reduced) }
        }
        panel.ignoresMouseEvents = !inside && !dragging && !surface.isComposing && !menuOpen
        let choices:[(String,String,String)]=[("chat","与小 C 聊聊","Chat"),("dictation","语音输入","Microphone"),("voice","语音通话","Phone"),("capture","圈选屏幕","Crop"),("history","对话历史","Clock"),("sound","声音",preferences.clawdSounds ? "Speaker":"SpeakerSlash"),("main","打开 Plaude","ArrowOutSquare")]
        let actions=preferences.companionHoverActions.compactMap { id -> ClawdHoverTools.Action? in
            guard let row=choices.first(where:{$0.0 == id}) else { return nil }
            return .init(id:id,title:ui(row.1),glyph:ClawdHoverTools.glyph(row.2),on:id == "sound" && preferences.clawdSounds)
        }
        let speechOnly=callWindow.companion.visible && callWindow.companion.lens == .reply
        hoverTools.update(body:panel.convertToScreen(bodyRect),screen:currentScreen,owner:panel,cursor:mouse,enabled:presentation == .desktop && panel.isVisible && !dragging && flightMotion == nil && !surface.hasInteraction && !menuOpen && !regionCapture.active && !inCall && (!callWindow.companion.visible || speechOnly),dark:preferences.appearance == "dark" || preferences.appearance == "system" && NSApp.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua,reduced:reduced,skin:activeProviderSkin,actions:actions)
        callWindow.observeCompanionCursor(mouse)
        pet.setAccessibilityValue(statusText)
        statusItem?.button?.toolTip = "Clawd · \(statusText)"
        let eye = CGPoint(x: panel.frame.minX+panel.frame.width*0.5, y: panel.frame.minY+panel.frame.height*11/45)
        pet.artwork.look(toward: CGPoint(x: mouse.x-eye.x, y: eye.y-mouse.y), enabled: ["clawd-idle-follow.svg", "clawd-idle-doze.svg", "clawd-mini-idle.svg", "clawd-mini-peek.svg"].contains(asset))
        pet.artwork.setPaused(phase == .sleeping && !hovered || reduced)
        if !preferences.desktopClawdDetached, !dragging { followDock() }
    }

    private var activeProviderSkin: ClawdProviderSkin {
        guard desktopCharacter == nil, store.mode == .code else { return .plaude }
        switch store.codeProvider {
        case .codex: return .codexDragon
        case .antigravity: return .antigravityCat
        case .pi: return .plaude
        }
    }

    private func syncSurfaceTheme(_ skin: ClawdProviderSkin) {
        let modeSkin = ClawdProviderSkin.active(mode: store.mode, provider: store.codeProvider)
        if ClawdProviderSkinState.shared.active != modeSkin { ClawdProviderSkinState.shared.active = modeSkin }
        if regionCapture.skin != modeSkin { regionCapture.skin = modeSkin }
        if surface.model.providerSkin != skin { surface.model.providerSkin = skin }
        if surface.model.colorScheme != preferences.colorScheme { surface.model.colorScheme = preferences.colorScheme }
        let targetAppearance: NSAppearance? = {
            switch preferences.appearance {
            case "dark": return NSAppearance(named: .darkAqua)
            case "light": return NSAppearance(named: .aqua)
            default: return nil
            }
        }()
        if surface.appearance?.name != targetAppearance?.name {
            surface.appearance = targetAppearance
        }
    }

    private func display(_ asset: String) {
        guard !inCall else { return }
        let skin = activeProviderSkin
        pet.artwork.setProviderSkin(skin)
        syncSurfaceTheme(skin)
        let key = asset + ":" + (desktopCharacter?.rawValue ?? "clawd") + ":" + skin.rawValue + (reduced ? ":reduced" : "")
        let mirrored = walkHeadingLeft && walk != nil || !preferences.desktopClawdDetached && dockMischievous && dockMirrored
        pet.artwork.setMirrored(mirrored)
        guard currentAsset != key else { return }; currentAsset = key
        poseSounds.clear()
        pet.artwork.display(asset, reduced: reduced)
    }
    private var bodyRect: CGRect {
        if let animated = pet.artwork.animatedBodyRect {
            return pet.convert(animated,from:pet.artwork).insetBy(dx:0,dy:-2)
        }
        // The upstream hit target includes padding. Remove it for attachment,
        // keeping the canonical 15-unit torso scale independent of hats/props.
        let box = theme.hitBox(asset: readyAsset.isEmpty ? "clawd-idle-follow.svg" : readyAsset).insetBy(dx: 1,dy: 1)
        let unit = pet.bounds.width/45
        return CGRect(x: (box.minX+15)*unit,y: (20-box.maxY)*unit,width: box.width*unit,height: box.height*unit)
    }
    private func refreshAttachment() {
        guard panel.isVisible, presentation != .hidden else { return }
        let body=panel.convertToScreen(bodyRect)
        callWindow.anchorCompanion(to:body,owner:panel,bodyWidth:pet.bounds.width/3)
        performance.updateAnchor(frame:body,screen:currentScreen,owner:panel,reduced:reduced,bodyWidth:pet.bounds.width/3)
    }
    /// Physics uses the stable foot of the existing 45-unit rig. Breathing,
    /// props and sampled torso bounds only affect the visual bubble anchor.
    private var motionBody:CGRect {
        let width=pet.bounds.width/3
        return panel.convertToScreen(CGRect(x:pet.bounds.midX-width/2,y:pet.bounds.height/9,width:width,height:width))
    }
    private func hitRect(asset: String) -> CGRect {
        if let animated=pet.artwork.animatedBodyRect { return pet.convert(animated,from:pet.artwork).insetBy(dx:-5,dy:-5) }
        let box = theme.hitBox(asset: asset), scale = pet.bounds.width/45
        return CGRect(x: (box.minX+15)*scale, y: (20-box.maxY)*scale, width: box.width*scale, height: box.height*scale).insetBy(dx: -5, dy: -5)
    }
    private func play(_ asset: String, seconds: Double) {
        cancelIdleRoutine()
        override = (asset, .now.addingTimeInterval(seconds)); stopWalk()
    }
    private func cancelIdleRoutine() { idlePoses.removeAll(); idlePoseDuration=nil }
    private func playIdlePose(_ pose: ClawdIdleRoutine.Pose) {
        idlePoseDuration=pose.duration
        override=(pose.asset,.now.addingTimeInterval(pose.duration+5))
        stopWalk()
        if readyAsset == pose.asset { override?.until = .now.addingTimeInterval(pose.duration);idlePoseDuration=nil }
    }
    private var lastMouseSample = NSEvent.mouseLocation
    private func idleGesture() {
        guard presentation == .desktop, !store.companionHasActiveWork, store.draft.isEmpty else { return }
        let routine=idleRotation.next()
        idlePoses=routine.poses
        playIdlePose(idlePoses.removeFirst())
        if let dream=routine.dream { performance.daydream(dream) }
    }
    private func react(_ name: String) {
        guard !allActivities.contains(where: { $0.phase == .notification }) else { return }
        let reaction = theme.manifest["reactions"][name]
        let file = reaction["file"].string.isEmpty ? reaction["files"].array.randomElement()?.string ?? "" : reaction["file"].string
        if !file.isEmpty { play(file, seconds: Double(reaction["duration"].integer ?? 2500)/1000); tick() }
    }
    private func startWalk() {
        let screen = currentScreen, marginX = screen.width*0.15, marginY = screen.height*0.15
        let minX = screen.minX+marginX, maxX = screen.maxX-marginX-panel.frame.width
        let minY = screen.minY+marginY, maxY = screen.maxY-marginY-panel.frame.height
        nextRoam = .now.addingTimeInterval(4)
        guard maxX > minX, maxY > minY else { return }
        for _ in 0..<8 {
            let end = CGPoint(x: CGFloat.random(in: minX...maxX), y: CGFloat.random(in: minY...maxY)), start = panel.frame.origin
            let distance = hypot(end.x-start.x, end.y-start.y)
            guard distance >= 100 else { continue }
            startWalk(to:end);return
        }
    }
    private func startWalk(to end:CGPoint) {
        stopInteractivePhysics()
        let start=panel.frame.origin,distance=hypot(end.x-start.x,end.y-start.y)
        guard distance>0.5*preferences.desktopClawdScale else { return }
        walkHeadingLeft=end.x<start.x
        guard let motion=ClawdCoopanionMotion(body:motionBody,window:panel.frame,screen:currentScreen),motion.walk(to:end) else { return }
        walk=motion;physicsAt=ProcessInfo.processInfo.systemUptime;display("clawd-mini-crabwalk.svg")
        // Wait for the unchanged upstream walking cel before translation.
        let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.stepWalk() } }
        RunLoop.main.add(timer,forMode:.common);walkTimer=timer
    }
    private func stepWalk() {
        guard let walk, presentation == .desktop, preferences.desktopClawdRoams, !reduced, !dragging, !hovered, !surface.isComposing, !menuOpen,
              !surface.hasInteraction,!callWindow.companion.visible,!performance.holdsMotion, !store.companionHasActiveWork else { stopWalk(); return }
        let now=ProcessInfo.processInfo.systemUptime,dt=now-physicsAt;physicsAt=now
        guard readyAsset == "clawd-mini-crabwalk.svg",let frame=walk.step(dt) else { return }
        panel.setFrameOrigin(walk.windowOrigin(frame))
        applyMotion(frame)
        if frame.mode != "walk" && frame.mode != "run" { stopWalk();savePosition();nextRoam = .now.addingTimeInterval(4) }
    }
    private func stopWalk() {
        guard walk != nil || walkTimer != nil else { return }
        if walk != nil { performance.cue(.skid) }
        walkTimer?.invalidate(); walkTimer = nil; walk = nil; walkHeadingLeft = false
        pet.artwork.pose(tilt:0)
        pet.artwork.setMirrored(false)
        nextRoam = .now.addingTimeInterval(4)
    }
    private func followDesktopAction(_ event: JSON) {
        guard callController.active,callController.medium == .text,!inCall,
              preferences.desktopClawdEnabled,!suspended,!dragging,!menuOpen,!surface.hasInteraction,!regionCapture.active,
              !callController.hasPendingDecision,
              !callWindow.companion.visible || callWindow.companion.lens == .reply,
              let action=ClawdDesktopAction(event,screens:ClawdCallIslandScreen.current) else { return }
        if desktopAction == nil {
            desktopActionOrigin=panel.frame.origin
            stopWalk();stopLanding();cancelIdleRoutine();hoverTools.hide()
            panel.parent?.removeChildWindow(panel)
        }
        let now=ProcessInfo.processInfo.systemUptime
        let sample=desktopActionSpring?.sample(at:now)
        let destination=action.destination(body:motionBody,window:panel.frame)
        desktopAction=action;desktopActionUntil = .now.addingTimeInterval(1.6)
        desktopActionReturning=false
        walkHeadingLeft=destination.x<panel.frame.minX
        desktopActionSpring=ClawdCallIslandSpring(frame:sample?.frame ?? panel.frame,
            target:CGRect(origin:destination,size:panel.frame.size),velocity:sample?.velocity ?? .zero,at:now)
        panel.ignoresMouseEvents=true;pet.desktopActionsEnabled=false
        panel.orderFrontRegardless();pet.artwork.setPaused(reduced)
        if desktopActionTimer == nil {
            let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.advanceDesktopAction() } }
            desktopActionTimer=timer;RunLoop.main.add(timer,forMode:.common)
        }
        advanceDesktopAction()
    }
    private func advanceDesktopAction() {
        guard let action=desktopAction,var spring=desktopActionSpring else { return }
        guard callController.active,callController.medium == .text,!inCall,
              callController.session == action.session,callController.lifetime == action.lifetime,
              Int(callController.controlRevision) == action.revision,!callController.hasPendingDecision,
              preferences.desktopClawdEnabled,!suspended,!dragging,
              !callWindow.companion.visible || callWindow.companion.lens == .reply else { endDesktopAction();return }
        let now=ProcessInfo.processInfo.systemUptime
        if !callController.busy,Date.now>=desktopActionUntil,!desktopActionReturning,let origin=desktopActionOrigin {
            if reduced { endDesktopAction();return }
            let current=spring.sample(at:now)
            spring=ClawdCallIslandSpring(frame:current.frame,target:CGRect(origin:origin,size:panel.frame.size),velocity:current.velocity,at:now)
            desktopActionSpring=spring;desktopActionReturning=true;walkHeadingLeft=origin.x<panel.frame.minX
        }
        if desktopActionReturning,spring.settled(at:now) { endDesktopAction();return }
        let frame=reduced ? spring.sample(at:now+1).frame:spring.sample(at:now).frame
        let moving = !reduced && !spring.settled(at:now)
        callWindow.companion.setActorMoving(moving)
        pet.artwork.setMirrored(moving && walkHeadingLeft)
        panel.ignoresMouseEvents=true
        panel.setFrameOrigin(frame.origin)
        display(moving ? "clawd-mini-crabwalk.svg":"clawd-idle-follow.svg")
        pet.artwork.setExpression(callController.expression)
        refreshAttachment()
        callWindow.observeCompanionCursor(pointerLocation())
    }
    private func endDesktopAction() {
        desktopActionTimer?.invalidate();desktopActionTimer=nil;desktopActionSpring=nil;desktopAction=nil;desktopActionReturning=false
        if let origin=desktopActionOrigin { panel.setFrameOrigin(origin) };desktopActionOrigin=nil
        pet.artwork.setMirrored(false);pet.desktopActionsEnabled=false
        panel.ignoresMouseEvents=desktopObservation.isCloaked(panel)
        configure();refreshAttachment()
        callWindow.companion.setActorMoving(false)
    }
    private func beginDrag() {
        stopInteractivePhysics()
        dismissCompanionMenus();hoverTools.hide()
        surface.setActorDragging(true);callWindow.companion.setDragging(true);callWindow.window?.makeFirstResponder(nil)
        if callWindow.companion.visible { callWindow.window?.ignoresMouseEvents=true }
        stopLanding();performance.cue(.grab)
        store.cancelClawdMischief()
        dockMischievous = false; dockReady = nil
        dragging = true; store.clawdHandDragging = true; stopWalk(); override = nil; cancelIdleRoutine()
        pet.cancelClick()
        // Drag an independent nonactivating window from the first movement.
        // Keeping it a child until crossing the frame lets AppKit reorder the
        // main window while SwiftUI is also replacing the dock anchor.
        panel.parent?.removeChildWindow(panel)
        panel.level = .floating
        if preferences.desktopClawdMini { normalOrigin = nil; configuredMini = false; preferences.desktopClawdMini = false }
        dockTimer?.invalidate(); dockTimer = nil
        panel.ignoresMouseEvents = false; tick()
        dragOrigin=panel.frame.origin
        if let frame=carryFrame { applyMotion(frame) }
        let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.stepCarry() } }
        RunLoop.main.add(timer,forMode:.common);dragTimer=timer
    }
    private func cancelDrag() {
        dragTimer?.invalidate();dragTimer=nil;dragOrigin=nil
        carryMotion=nil;carryFrame=nil
        pet.cancelGesture()
        dragging = false
        surface.setActorDragging(false);callWindow.companion.setDragging(false)
        if callWindow.companion.visible { callWindow.window?.ignoresMouseEvents=false }
        pet.artwork.pose(tilt: 0)
        if store.clawdHandDragging { store.clawdHandDragging = false }
        if preferences.clawdDropTargetActive { preferences.clawdDropTargetActive = false }
    }
    private func drag(to origin: CGPoint) {
        dragOrigin=origin;panel.setFrameOrigin(origin)
        stepCarry();refreshAttachment()
        if !preferences.desktopClawdDetached, primaryWindow?.frame.contains(pointerLocation()) != true { detach() }
        let target = preferences.desktopClawdDetached && canDropInMainWindow
        if target != preferences.clawdDropTargetActive {
            preferences.clawdDropTargetActive = target
            if target {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                performance.cue(.petNudge)
            }
        }
    }
    private func stepCarry() {
        guard dragging,!reduced,let motion=carryMotion else { return }
        let now=ProcessInfo.processInfo.systemUptime
        if let frame=motion.step(now-physicsAt) { carryFrame=frame;applyMotion(frame) }
        physicsAt=now
    }
    private func endDrag() {
        dragTimer?.invalidate();dragTimer=nil;dragOrigin=nil
        let dock = canDropInMainWindow
        let velocity=carryFrame?.velocity ?? .zero,impact=hypot(velocity.x,velocity.y)
        if impact>700 { performance.cue(.whoosh) }
        if reduced { performance.cue(.land,value:impact>1000 ? 1:0) }
        dragging = false; store.clawdHandDragging = false; preferences.clawdDropTargetActive = false; override = nil; cancelIdleRoutine()
        surface.setActorDragging(false);callWindow.companion.setDragging(false)
        if callWindow.companion.visible { callWindow.window?.ignoresMouseEvents=false }
        if dock {
            carryMotion=nil;carryFrame=nil
            if !reduced { pendingDockLanding = (panel.frame.origin, velocity) }
            awaitingDockUntil = .now.addingTimeInterval(0.75)
            preferences.desktopClawdDetached = false
            followDock(animate: !reduced)
            mouseStillSince = .now; tick(); return
        }
        if !preferences.desktopClawdDetached { detach() }
        let nearEdge = abs(panel.frame.midX - currentScreen.maxX) < 34
        preferences.desktopClawdMini = nearEdge
        mouseStillSince = .now; nextRoam = .now.addingTimeInterval(8)
        if !reduced, !nearEdge { settle() }
        else { carryMotion=nil;carryFrame=nil;pet.artwork.pose(tilt:0);fitToScreen();savePosition();performance.react("land",busy:store.companionHasActiveWork) }
        tick()
    }
    private func settle() {
        stopLanding()
        stopInteractivePhysics()
        guard let motion=carryMotion,let initial=carryFrame,initial.mode == "air" else { carryMotion=nil;carryFrame=nil;return }
        flightMotion=motion;carryMotion=nil;physicsAt=ProcessInfo.processInfo.systemUptime
        lastFlightVelocity = initial.velocity; hasFlightVelocity = true
        let t = Timer(timeInterval: 1/60, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self,self.presentation == .desktop,!self.dragging,let motion=self.flightMotion else { self?.stopLanding();return }
            let now=ProcessInfo.processInfo.systemUptime,dt=now-self.physicsAt;self.physicsAt=now
            guard let frame=motion.step(dt) else { self.stopLanding();return }
            if self.hasFlightVelocity {
                let prev = self.lastFlightVelocity, curr = frame.velocity
                // Wall impact: horizontal velocity reversal with real momentum.
                if abs(prev.x) > 150 && curr.x * prev.x < 0 {
                    let level = abs(prev.x) > 650 ? 2 : abs(prev.x) > 350 ? 1 : 0
                    self.performance.cue(.petBounce, value: level)
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                // Floor impact: downward plunge abruptly arrested or bounced.
                if prev.y < -170 && curr.y >= -25 {
                    let level = abs(prev.y) > 720 ? 2 : abs(prev.y) > 380 ? 1 : 0
                    self.performance.cue(.petBounce, value: level)
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    self.pet.landingDust = 0.02
                }
            }
            if let dust = self.pet.landingDust {
                let nextDust = dust + dt / 0.34
                self.pet.landingDust = nextDust >= 1 ? nil : nextDust
            }
            self.lastFlightVelocity = frame.velocity; self.hasFlightVelocity = true
            self.carryFrame=frame
            self.panel.setFrameOrigin(motion.windowOrigin(frame))
            self.applyMotion(frame)
            if frame.mode == "idle" {
                let landingImpact = abs(self.lastFlightVelocity.y)
                self.stopLanding();self.carryFrame=nil;self.savePosition()
                if !self.reduced && landingImpact > 90 {
                    self.interactivePhysics.triggerImpact(intensity: min(1.2, landingImpact / 380))
                    self.ensureInteractivePhysicsRunning()
                }
                self.tick()
            }
        } }
        RunLoop.main.add(t, forMode: .common); landingTimer = t
    }
    private func ensureInteractivePhysicsRunning() {
        guard !reduced, !dragging, flightMotion == nil, walk == nil, dockLanding == nil else {
            stopInteractivePhysics(); return
        }
        guard interactivePhysicsTimer == nil else { return }
        interactivePhysicsAt = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepInteractivePhysics() }
        }
        timer.tolerance = 0.002
        RunLoop.main.add(timer, forMode: .common)
        interactivePhysicsTimer = timer
    }
    private func stepInteractivePhysics() {
        guard !reduced, presentation == .desktop, !dragging, flightMotion == nil, walk == nil, dockLanding == nil else {
            stopInteractivePhysics(); return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = now - interactivePhysicsAt
        interactivePhysicsAt = now
        let output = interactivePhysics.step(dt)
        pet.applyInteractiveTransform(
            tilt: output.tilt,
            scaleX: output.scaleX,
            scaleY: output.scaleY,
            offsetX: output.offsetX,
            hopY: output.hopY
        )
        pet.landingDust = output.dust
        if let speed = output.landedSpeed {
            let level = speed > 240 ? 1 : 0
            performance.cue(.petBounce, value: level)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if !interactivePhysics.isActive {
            stopInteractivePhysics()
        }
    }
    private func stopInteractivePhysics() {
        interactivePhysicsTimer?.invalidate()
        interactivePhysicsTimer = nil
        interactivePhysics.reset()
        pet.resetInteractiveTransform()
        if flightMotion == nil && dockLanding == nil { pet.landingDust = nil }
    }
    private func stopLanding() {
        let ownedPose=flightMotion != nil || dockLanding != nil || landingTimer != nil
        flightMotion=nil; hasFlightVelocity = false; lastFlightVelocity = .zero
        if dockLanding != nil || pendingDockLanding != nil { lastDockFrame = .zero }
        landingTimer?.invalidate(); landingTimer = nil; dockLanding = nil; pendingDockLanding = nil
        pet.landingDust = nil
        if ownedPose { pet.artwork.pose(tilt: 0) }
    }
    private func applyMotion(_ frame:ClawdCoopanionMotion.Frame) {
        pet.artwork.pose(tilt:frame.tilt,scaleX:frame.scaleX,scaleY:frame.scaleY,grounded:true,notifyBodyFrame:false)
        if dragging,let origin=dragOrigin,let grip=pet.gripPoint,let reference=pet.gripReference {
            let delta=pet.artwork.displacement(of:grip,from:reference)
            panel.setFrameOrigin(CGPoint(x:origin.x-delta.x,y:origin.y+delta.y))
        }
        refreshAttachment()
        let cues:[String:ClawdSoundCue]=["step":.step,"skid":.skid,"land":.land,"squeak":.squeak,"whoosh":.whoosh,"chirps":.chirps]
        for name in frame.sounds {
            if let value=cues[name] { performance.cue(value) }
        }
    }
    private func resizeActor(to scale:Double) {
        sizeTimer?.invalidate();sizeTimer=nil
        guard !reduced,panel.isVisible else { drawnScale=scale;sizeSpring=ClawdCoopanionSizeSpring(scale);applyActorSize();return }
        sizeSpring.set(scale)
        var previous=ProcessInfo.processInfo.systemUptime
        let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self else { return }
            let now=ProcessInfo.processInfo.systemUptime,dt=now-previous;previous=now
            guard let (value,moving)=self.sizeSpring.step(dt) else { self.drawnScale=scale;self.applyActorSize();self.sizeTimer?.invalidate();self.sizeTimer=nil;return }
            self.drawnScale=value;self.applyActorSize()
            if !moving { self.sizeTimer?.invalidate();self.sizeTimer=nil }
        } }
        RunLoop.main.add(timer,forMode:.common);sizeTimer=timer
    }
    private func applyActorSize() {
        let size=120*drawnScale,feet=CGPoint(x:panel.frame.midX,y:panel.frame.minY+panel.frame.height/9)
        panel.setFrame(CGRect(x:feet.x-size/2,y:feet.y-size/9,width:size,height:size),display:true)
        if !preferences.desktopClawdDetached { followDock() }
        refreshAttachment()
        callWindow.anchorCompanion(to:panel.convertToScreen(bodyRect),owner:panel,bodyWidth:pet.bounds.width/3)
    }
    private func startDockLanding(from origin: CGPoint, velocity: CGPoint, to frame: CGRect, in window: NSWindow) {
        stopLanding()
        let distance = hypot(frame.minX-origin.x, frame.minY-origin.y)
        let motion = ClawdDockLanding(distance: distance, velocity: hypot(velocity.x,velocity.y),
                                      direction: frame.minX-origin.x, scale: preferences.desktopClawdScale)
        dockLanding = DockLanding(origin: CGPoint(x:origin.x-window.frame.minX,y:origin.y-window.frame.minY), motion:motion, since:.now)
        panel.setFrame(CGRect(origin:origin,size:frame.size),display:true)
        let timer = Timer(timeInterval:1/60,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepDockLanding() }
        }
        RunLoop.main.add(timer,forMode:.common); landingTimer = timer
    }
    private func stepDockLanding() {
        guard var landing = dockLanding, presentation == .docked, !dragging, !reduced,
              let window = panel.parent, window.isVisible, !window.isMiniaturized, !NSApp.isHidden,
              let view = dockView, view.window === window else {
            stopLanding(); followDock(); return
        }
        // Re-resolve the anchor while SwiftUI lays out or the parent moves.
        let anchor = window.convertToScreen(view.convert(view.bounds,to:nil))
        let size = 120 * drawnScale
        let target = CGRect(x:anchor.midX-size/2,y:anchor.minY-size/10,width:size,height:size)
        lastDockFrame = target
        let pose = landing.motion.frame(at:Date.now.timeIntervalSince(landing.since))
        let start = CGPoint(x:landing.origin.x+window.frame.minX,y:landing.origin.y+window.frame.minY)
        panel.setFrameOrigin(CGPoint(x:start.x+(target.minX-start.x)*pose.travel,
                                     y:start.y+(target.minY-start.y)*pose.travel+pose.height))
        pet.artwork.pose(tilt:pose.tilt,scaleX:pose.scaleX,scaleY:pose.scaleY,grounded:true)
        pet.landingDust = pose.dust
        if pose.travel >= 1, !landing.impacted {
            landing.impacted = true; dockLanding = landing
            performance.cue(.land,value:1)
            performance.cue(.petDockSnap)
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        if pose.finished {
            stopLanding(); panel.setFrame(target,display:true); refreshAttachment()
        }
    }
    var canDropInMainWindow: Bool {
        guard store.clawdAllowed, let primaryWindow, primaryWindow.isVisible, !primaryWindow.isMiniaturized,
              !NSApp.isHidden, primaryWindow.isOnActiveSpace, primaryWindow.occlusionState.contains(.visible),
              let content = primaryWindow.contentView, primaryWindow.alphaValue > 0.01 else { return false }
        let point = pointerLocation()
        let contentFrame = primaryWindow.convertToScreen(content.convert(content.bounds,to:nil))
        guard contentFrame.insetBy(dx:8,dy:8).contains(point) else { return false }
        // Ask AppKit which window would really receive a click here, across all
        // apps. Only our dragged actor/bubble may be skipped; a covering window
        // or a window on another Space can never be a drop target.
        var hit = NSWindow.windowNumber(at:point,belowWindowWithWindowNumber:0)
        for _ in 0..<3 {
            if hit == primaryWindow.windowNumber { return true }
            guard hit > 0, hit == panel.windowNumber || hit == surface.windowNumber else { return false }
            let next = NSWindow.windowNumber(at:point,belowWindowWithWindowNumber:hit)
            guard next != hit else { return false }; hit = next
        }
        return false
    }
    private func detach() {
        panel.parent?.removeChildWindow(panel); preferences.desktopClawdDetached = true
        panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        dockTimer?.invalidate(); dockTimer = nil; dockMischievous = false; dockReady = nil
        // Restore real UI components immediately. The view's onDisappear also
        // cancels its choreography task, so nothing keeps playing off-screen.
        store.cancelClawdMischief()
        nextRoam = .now.addingTimeInterval(8)
    }
    private func updateDock(_ view: NSView, role: ClawdRole, mischievous: Bool, mirrored: Bool, ready: (() -> Void)?) {
        guard configuredPresentation == .docked else { if presentation == .hidden { hideDock() }; return }
        dockView = view; dockRole = role; dockMischievous = mischievous; dockMirrored = mirrored; dockReady = ready
        guard !inCall else { hideDock();return }
        if readyAsset == role.assetName + ".svg" { ready?() }
        guard !dragging else { return }
        followDock()
        if mischievous, dockTimer == nil {
            let timer = Timer(timeInterval: 1/60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.followDock() } }
            RunLoop.main.add(timer, forMode: .common); dockTimer = timer
        } else if !mischievous { dockTimer?.invalidate(); dockTimer = nil }
    }
    private func followDock(animate: Bool = false) {
        guard presentation == .docked else { if presentation == .hidden { hideDock() }; return }
        guard !dragging, !surface.isComposing, !menuOpen else { return }
        guard let view = dockView, let window = view.window, window.isVisible, !window.isMiniaturized, !NSApp.isHidden, window.isOnActiveSpace else {
            if Date.now >= awaitingDockUntil { panel.orderOut(nil) }; return
        }
        awaitingDockUntil = .distantPast
        primaryWindow = window; window.isReleasedWhenClosed = false
        let anchor = window.convertToScreen(view.convert(view.bounds, to: nil))
        let size = 120 * drawnScale
        let frame = CGRect(x: anchor.midX-size/2, y: anchor.minY-size/10, width: size, height: size)
        if dockLanding != nil { lastDockFrame = frame; return }
        guard frame != lastDockFrame || panel.parent !== window || abs(panel.frame.width-size) > 0.5 || !panel.isVisible else { return }
        lastDockFrame = frame
        panel.level = window.level; panel.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        let attaching = panel.parent !== window
        if attaching { panel.parent?.removeChildWindow(panel); window.addChildWindow(panel, ordered: .above) }
        if let release = pendingDockLanding, !reduced, panel.isVisible {
            startDockLanding(from:release.origin,velocity:release.velocity,to:frame,in:window)
        } else if (animate || attaching) && !reduced && panel.isVisible {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.24; panel.animator().setFrame(frame, display: true) }
        } else { panel.setFrame(frame, display: true) }
        // Stay immediately above this window, including when another app
        // covers it. Never pull a background/hidden parent to the front.
        if attaching || !panel.isVisible { panel.order(.above, relativeTo: window.windowNumber) }
    }
    private func fitToScreen(animate: Bool = false) {
        guard preferences.desktopClawdDetached else { followDock(); return }
        var frame = DesktopClawdGeometry.fitted(panel.frame, to: screens)
        if preferences.desktopClawdMini {
            let screen = currentScreen
            frame.origin.x = screen.maxX-frame.width*(hovered ? 0.68 : 0.514)
        }
        if animate { NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().setFrame(frame, display: true) } }
        else { panel.setFrame(frame, display: true) }
    }
    private func savePosition() {
        guard preferences.desktopClawdDetached, lastSavedOrigin != panel.frame.origin else { return }
        lastSavedOrigin = panel.frame.origin
        defaults.set([Double(panel.frame.minX), Double(panel.frame.minY)], forKey: "desktopClawdPosition")
    }

    func selectConversation(_ row: ClawdConversation) {
        guard row.mode != .bot else { return }
        if quickTarget != row.id { cancelQuickDictation();surface.setAwaitingReply(false);performance.endDialogue() }
        surface.selectConversation(row.id == ClawdConversation.newChatID || row.id == "__draft__" ? nil:row.id)
        drafts[quickTarget] = quickDraft; quickTarget = row.id; quickMode = row.mode
        quickDraft = drafts[row.id] ?? ""; quickError = nil
        refreshQuickCopy()
        replyTarget=row.id;performance.beginDialogue(session:row.id)
    }
    private func refreshQuickCopy() {
        quickCopyLocale=store.interfaceLocale
        surface.model.locale=store.interfaceLocale
        quickPlaceholder=HomeCopy.prompt(code:quickMode == .code,locale:quickCopyLocale,excluding:quickPlaceholder)
        statusItem?.menu=makeMenu()
        statusItem?.button?.setAccessibilityLabel(ui("Clawd 桌宠菜单"))
        if conversationMenuPresented,surface.isMenuPresented {
            surface.model.menuTitle=ui("选择会话")
            surface.updateMenu(conversationActions())
        }
    }
    private func ui(_ key:String)->String { InterfaceLanguage.text(key,locale:store.interfaceLocale) }
    func toggleQuickChat() {
        if surface.hasInteraction,!surface.isClosingConversation {
            if let editor=surface.firstResponder as? ComposerTextView { quickDraft=editor.string }
            cancelQuickDictation();surface.dismissConversation();performance.endDialogue();replyTarget=nil
        } else { showQuickChat() }
    }
    func showQuickChat() {
        guard !inCall else { callWindow.show();return }
        guard preferences.desktopClawdEnabled, !dragging else { return }
        prepareSurface(.work)
        guard presentation == .desktop else { showMainWindow(); store.composerFocusRevision += 1; return }
        if surface.isComposing { performance.prepareInteractionAudio(visible:panel.isVisible && !inCall);surface.showComposer();return }
        if !panel.isVisible {
            showMainWindow(); followDock()
            guard panel.isVisible else { store.composerFocusRevision += 1; return }
        }
        stopWalk()
        conversations = store.clawdConversations(); rows = conversations
        // Reopening the tiny composer continues the last chosen conversation,
        // even when a different background task now has a higher priority.
        if let row = rows.first(where: { $0.id == quickTarget }),row.id != "__draft__" { selectConversation(row) }
        else { selectConversation(.newChat) }
        surface.anchor(to: panel.convertToScreen(bodyRect), screen: currentScreen, owner: panel, reduced: reduced, bodyWidth: pet.bounds.width/3)
        performance.prepareInteractionAudio(visible:panel.isVisible && !inCall)
        surface.showComposer(); store.clawdInteractionHeld = true
        panel.ignoresMouseEvents = false
    }
    func resizeQuickChat(height: CGFloat) { surface.resizeComposer(height: height) }
    func toggleReplyReading() {
        if surface.model.awaitingReply { surface.showComposer();return }
        guard surface.isComposing,!surface.isMenuPresented,!voice.active,!surface.model.voicePermissionPending,
              selectedConversation?.reply.isEmpty == false else { return }
        // A double-click on reply chrome must never commit or destroy an IME
        // composition that is still in progress in the input field.
        if let editor=surface.firstResponder as? ComposerTextView,editor.hasMarkedText() { return }
        performance.cue(.select)
        surface.setReplyReading(!surface.model.readingReply)
    }
    private func conversationActions()->[ClawdSurfaceAction] {
        var actions = [ClawdSurfaceAction(id:ClawdConversation.newChatID,title:ui("新对话"),icon:.rest,symbol:.newChat,perform: { [weak self] in self?.selectConversation(.newChat) })]
        actions += conversations.filter { $0.id != "__draft__" }.map { row in
            ClawdSurfaceAction(id: row.id, title: row.id == "__draft__" || row.title == "New chat" ? ui("新对话") : row.title,
                               icon: row.id == quickTarget ? .done : .think, perform: { [weak self] in
                guard let self, let latest = self.conversations.first(where: { $0.id == row.id }) else { return }
                self.selectConversation(latest)
            })
        }
        actions.append(.init(id:"__clawd_open_main__",title:ui("在主窗口继续"),icon:.workspace,symbol:.window,perform: { [weak self] in self?.showSelectedConversation() }))
        return actions
    }
    private func showDesktopCharacterMenu() {
        guard !inCall, !dragging, presentation == .desktop else { return }
        prepareSurface(.menu)
        stopWalk(); performance.interrupt()
        surface.anchor(to: panel.convertToScreen(bodyRect), screen: currentScreen, owner: panel, reduced: reduced, bodyWidth: pet.bounds.width / 3)
        let roles: [CompanionCallCharacter?] = [nil]
        let actions = roles.map { role in
            ClawdSurfaceAction(
                id: "desktop-character-" + (role?.rawValue ?? "clawd"),
                title: ui(role?.displayName ?? "小 C"),
                icon: role == desktopCharacter ? .done : .think,
                symbol: .settings,
                perform: { [weak self] in self?.selectDesktopCharacter(role) }
            )
        }
        performance.prepareInteractionAudio(visible: panel.isVisible && !inCall)
        surface.showMenu(actions, title: ui("桌宠角色"))
    }
    private func selectDesktopCharacter(_ next: CompanionCallCharacter?) {
        guard next != desktopCharacter else { return }
        desktopCharacter = next
        if let next { defaults.set(next.rawValue, forKey: "desktopClawdCharacter") }
        else { defaults.removeObject(forKey: "desktopClawdCharacter") }
        pet.artwork.setCharacter(next)
        performance.setCharacter(next)
        currentAsset = ""
        callController.syncDesktopCharacter(next)
        statusItem?.menu = makeMenu()
        tick()
    }
    func showConversationMenu() {
        guard surface.isComposing,!voice.active else { return }
        conversationMenuPresented=true
        surface.showMenu(conversationActions(),title:ui("选择会话"))
    }

    func toggleQuickDictation() {
        guard store.duetVoice == nil else { showMainWindow(); return }
        guard store.botVoice?.active != true else { Task { await store.revealBotVoice() }; showMainWindow(); return }
        guard !inCall else { callWindow.show();return }
        guard presentation == .desktop, surface.isComposing, !surface.isMenuPresented, voice.phase != .finishing else { return }
        if surface.model.readingReply { surface.setReplyReading(false) }
        if voice.active {
            let epoch=dictationEpoch
            Task { await voice.finish();guard epoch == dictationEpoch else { return };voiceTarget=nil;surface.focusEditor() }
            return
        }
        guard !store.isDictating else { quickError="请先完成主窗口的听写";return }
        quickError=nil;voicePrefix=quickDraft;voiceTarget=quickTarget;dictationEpoch=UUID()
        let prefix=voicePrefix,target=quickTarget
        performance.interrupt()
        voice.start { [weak self] text in
            guard let self,self.voiceTarget == target,self.quickTarget == target,
                  self.presentation == .desktop,self.surface.isComposing else { return }
            self.quickDraft=prefix+(prefix.isEmpty || prefix.hasSuffix(" ") || prefix.hasSuffix("\n") || text.isEmpty ? "" : " ")+text
        }
    }
    func cancelQuickDictation(restore: Bool = false) {
        if restore,voiceTarget == quickTarget { quickDraft=voicePrefix }
        dictationEpoch=UUID();voiceTarget=nil;voice.cancel()
    }

    var canStopQuickReply:Bool { selectedConversation?.running == true && selectedConversation?.cancelling == false && !quickSubmitting }
    func stopQuickReply() {
        guard canStopQuickReply else { return }
        if store.cancelFromCompanion(session:quickTarget) { performance.stopReplyPresentation(session:quickTarget);performance.cue(.select);conversations=store.clawdConversations();tick() }
        else { quickError=store.error }
    }

    func submitQuickChat() {
        guard canSubmit else { return }
        let text = quickDraft, target = quickTarget, mode = quickMode
        let firstReply=selectedConversation?.reply.isEmpty != false
        performance.beginDialogue(session:target);performance.cue(.select)
        quickSubmitting = true; quickError = nil;quickDraft=""
        if firstReply { surface.setAwaitingReply(true) }
        Task {
            defer { quickSubmitting = false }
            do {
                let session = try await store.submitFromCompanion(text, session: target, expectedMode: mode, desktopPet: true)
                if quickTarget == target {
                    let nextDraft=quickDraft
                    replyTarget=session
                    if let row=store.clawdConversations().first(where: { $0.id == session }),row.ownsReply {
                        performance.acceptTurn(session:session,turnID:row.turnID)
                    } else { performance.beginDialogue(session:session) }
                    drafts[target]="";quickTarget=session
                    quickMode=store.clawdConversations().first(where: { $0.id == session })?.mode ?? mode
                    quickDraft=nextDraft;surface.selectConversation(session);surface.focusEditor()
                }
            } catch {
                surface.setAwaitingReply(false)
                let next=drafts[target] ?? ""
                let recovered=text+(next.isEmpty ? "":"\n"+next)
                drafts[target]=recovered
                if quickTarget == target { quickDraft=recovered;quickError=error.localizedDescription }
            }
            conversations = store.clawdConversations(); tick()
        }
    }
    func showSelectedConversation() {
        let target = quickTarget
        Task { await store.revealCompanionConversation(target); showMainWindow(); store.composerFocusRevision += 1 }
    }
    func showMainWindow() {
        callWindow.companion.collapse()
        performance.endDialogue();surface.hide(); replyTarget = nil; NSApp.unhide(nil); NSApp.activate(ignoringOtherApps: true)
        if primaryWindow == nil {
            primaryWindow=NSApp.windows.first { !($0 is NSPanel) && ($0.canBecomeMain || $0.styleMask.contains(.titled)) }
            primaryWindow?.isReleasedWhenClosed=false
        }
        if let primaryWindow {
            if primaryWindow.isMiniaturized { primaryWindow.deminiaturize(nil) }
            primaryWindow.makeKeyAndOrderFront(nil)
        }
    }
    func showCall() {
        let row=selectedConversation
        let session=row?.mode == .chat && row?.id != ClawdConversation.newChatID && row?.id != "__draft__" ? row?.id:nil
        showCall(session:session)
    }
    func showCall(character: CompanionCallCharacter) { showCall(session: nil, character: character, explicitCharacter: true) }
    func showCallForWake() { showCall(session: nil, character: nil, explicitCharacter: true) }

    private func showCall(session:String?, character: CompanionCallCharacter? = nil, explicitCharacter: Bool = false) {
        if !callController.voiceCall && !store.requireCallModel() {
            showMainWindow()
            return
        }
        store.botVoice?.end()
        prepareSurface(.voice)
        if callController.active {
            if callController.medium == .text { callController.enableVoice() }
            if explicitCharacter { callController.selectCharacter(character) }
            else if let desktopCharacter { callController.selectCharacter(desktopCharacter) }
        }
        else if !callController.active {
            let selected = explicitCharacter ? character : desktopCharacter ?? CompanionCallCharacter.launchSelection
            callController.start(session:session, character:selected)
        }
        callWindow.show()
    }
    func showCompanion(focusEditor: Bool = true) {
        guard !dragging else { return }
        if inCall { callWindow.show(); return }
        if !preferences.desktopClawdEnabled { preferences.desktopClawdEnabled = true }
        prepareSurface(.companion)
        if !panel.isVisible || !companionDockAvailable && !preferences.desktopClawdDetached {
            panel.parent?.removeChildWindow(panel);panel.level = .floating
            panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
            panel.setFrame(DesktopClawdGeometry.fitted(panel.frame,to:screens),display:false)
            pet.desktopActionsEnabled=true;panel.orderFrontRegardless()
        }
        callWindow.anchorCompanion(to:panel.convertToScreen(bodyRect),owner:panel,bodyWidth:pet.bounds.width/3)
        callWindow.companion.navigate(.conversation)
        callController.defaultCharacter = desktopCharacter
        if !focusEditor { callController.startText(character: desktopCharacter) }
        callWindow.companion.show(pin:focusEditor)
    }
    func beginCompanionDictation(_ trigger: ClawdCompanionDictation.Trigger) {
        let dictation=callController.companionDictation
        guard preferences.desktopClawdEnabled, !inCall, !dragging, !regionCapture.active,
              !callController.assistantEnding, !callController.historyLoading, !dictation.voice.active,
              !store.companionTranslations.contains(where: \.running), callController.session != nil || !callController.busy else { return }
        if (NSApp.keyWindow?.firstResponder as? ComposerTextView)?.hasMarkedText() == true { return }
        showCompanion(focusEditor: trigger == .button)
        guard callWindow.companion.visible else { return }
        dictation.start(trigger)
    }
    private func startCallAnnotationCapture(frontPID: pid_t? = nil, at origin: CGPoint? = nil) {
        guard let identity = callController.screenAnnotationIdentity else { return }
        guard !regionCapture.active else { callController.cancelScreenAnnotation(); return }
        selectionMonitor.dismiss()
        callAnnotationCaptureID = identity
        regionCapture.start(frontPID:frontPID ?? lastExternalApplication,at:origin,annotate:true,allowsTranslation:false,destinationIsCurrent:{ [weak self] in
            self?.callController.screenAnnotationIdentity == identity && self?.callController.screenAnnotationRecording == true
        })
        if regionCapture.active { callWindow.presentScreenSelection() }
        else { callController.cancelScreenAnnotation() }
    }
    private func quickChatDidClose() {
        if !surface.isMenuPresented { conversationMenuPresented=false }
        if !surface.isComposing { cancelQuickDictation() }
        let held=surface.hasInteraction || menuOpen || performance.holdsMotion || inCall
        if store.clawdInteractionHeld != held { store.clawdInteractionHeld=held }
        mouseStillSince = .now; nextRoam = .now.addingTimeInterval(8)
    }
    func menuWillOpen(_ menu: NSMenu) { prepareSurface(.menu);statusMenuOpen = true; store.clawdInteractionHeld = true; menu.items.forEach { item in
        if item.action == #selector(toggleEnabled) { item.title=ui(preferences.desktopClawdEnabled ? "隐藏桌宠":"显示桌宠") }
    } }
    func menuDidClose(_ menu: NSMenu) { statusMenuOpen = false; store.clawdInteractionHeld = inCall || surface.isComposing; nextRoam = .now.addingTimeInterval(8) }
    private func openContextMenu(_ event: NSEvent) {
        guard presentation == .desktop else { return }
        let closing = surface.isMenuPresented && !conversationMenuPresented
        prepareSurface(.menu)
        if closing { return }
        stopWalk(); performance.interrupt()
        surface.anchor(to: panel.convertToScreen(bodyRect), screen: currentScreen, owner: panel, reduced: reduced, bodyWidth: pet.bounds.width/3)
        let companionTitle = desktopCharacter.map { ui("对话") + " · " + $0.displayName } ?? ui("与小 C 聊聊")
        let actions:[ClawdSurfaceAction]=[
            .init(id:"companion",title:companionTitle,icon:.think,symbol:.chat,perform: { [weak self] in self?.showCompanion() }),
            .init(id:"history",title:ui("对话历史"),icon:.context,symbol:.history,perform: { [weak self] in self?.showCompanionLens(.history) }),
            .init(id:"tasks",title:ui("后台任务"),icon:.context,symbol:.tasks,perform: { [weak self] in self?.showCompanionLens(.tasks) }),
            .init(id:"music",title:ui("音乐播放器"),icon:.context,symbol:.music,perform: { [weak self] in self?.showCompanionLens(.music) }),
            .init(id:"settings",title:ui("桌宠设置…"),icon:.context,symbol:.settings,perform: { [weak self] in self?.settingsAction() }),
            .init(id:"hide",title:ui("隐藏桌宠"),icon:.rest,symbol:.hide,perform: { [weak self] in self?.toggleEnabled() })
        ]
        performance.prepareInteractionAudio(visible:panel.isVisible && !inCall)
        surface.showMenu(actions)
    }
    private func showCompanionLens(_ lens: ClawdCompanionPresentation.Lens) {
        showCompanion()
        guard !inCall, presentation == .desktop else { return }
        callWindow.companion.navigate(lens)
        if lens == .history { Task { await store.refreshSessions() } }
    }
    private func dismissCompanionMenus() {
        guard let request = store.referenceMenu, request.externalPresentation,
              let owner = request.sourceView?.window,
              owner === surface || callWindow.containsPresentationWindow(owner) else { return }
        request.closePresentation?()
    }
    private enum DesktopSurface { case companion,work,menu,voice }
    /// Every entry hands off through the same native owners. Close the actual
    /// child menu before hiding its source, commit editing to its existing
    /// draft, and leave only the chosen role interactive during its arrival.
    private func prepareSurface(_ destination:DesktopSurface) {
        hoverTools.hide();dismissCompanionMenus();stopWalk();stopLanding()
        if destination != .work {
            if let editor=surface.firstResponder as? ComposerTextView { quickDraft=editor.string }
            surface.makeFirstResponder(nil);cancelQuickDictation(restore:true)
            surface.hide();performance.endDialogue()
        }
        if destination != .companion { callWindow.companion.collapse() }
    }
    private func makeMenu() -> NSMenu {
        let menu = NSMenu(); menu.delegate = self
        func add(_ title: String, _ action: Selector, key: String = "") {
            let item=NSMenuItem(title:ui(title),action:action,keyEquivalent:key);item.target=self
            if !key.isEmpty { item.keyEquivalentModifierMask = [.control, .option] }
            menu.addItem(item)
        }
        add("与小 C 聊聊", #selector(companionAction), key: " ")
        add("工作会话输入", #selector(quickAction))
        add(inCall ? "返回通话":"语音通话", #selector(callAction))
        add("打开 Plaude", #selector(mainAction), key: "\r")
        menu.addItem(.separator())
        add("桌宠设置…", #selector(settingsAction)); add(preferences.desktopClawdEnabled ? "隐藏桌宠" : "显示桌宠", #selector(toggleEnabled))
        return menu
    }
    @objc private func quickAction() { if !inCall,!preferences.desktopClawdEnabled { preferences.desktopClawdEnabled = true }; showQuickChat() }
    @objc private func companionAction() { showCompanion() }
    @objc private func callAction() { showCall() }
    @objc private func mainAction() { showMainWindow() }
    @objc private func toggleEnabled() { preferences.desktopClawdEnabled.toggle() }
    @objc private func settingsAction() { showMainWindow(); store.openSettings("clawd") }
    @objc func resetPosition() {
        if !preferences.desktopClawdDetached { detach() }
        stopWalk(); preferences.desktopClawdMini = false; configuredMini = false; normalOrigin = nil; hovered = false
        if let screen = NSScreen.main { panel.setFrameOrigin(CGPoint(x: screen.visibleFrame.maxX-panel.frame.width-40, y: screen.visibleFrame.minY+24)) }
        fitToScreen(); savePosition(); nextRoam = .now.addingTimeInterval(8)
    }
    private func suspend() {
        suspended = true
        if desktopAction != nil { endDesktopAction() }
        sizeTimer?.invalidate();sizeTimer=nil
        hoverTools.hide()
        wakeListener.stop()
        selectionMonitor.stop(); regionCapture.cancel();callWindow.companion.collapse()
        callController.end();cancelQuickDictation()
        performance.stop(); stopLanding()
        store.cancelClawdMischief(); cancelDrag()
        stopWalk(); timer?.invalidate(); timer = nil; pet.artwork.setPaused(true)
        attachmentTimer?.invalidate(); attachmentTimer = nil
    }
    private func resume() {
        suspended = false; mouseStillSince = .now; idleSince = .now
        override = nil; cancelIdleRoutine(); currentAsset = ""; readyAsset = ""; nextRoam = .now.addingTimeInterval(8)
        fitToScreen(); configure(); pet.artwork.setPaused(presentation == .hidden || reduced)
    }
    func stop() {
        suspended = true
        if desktopAction != nil { endDesktopAction() }
        sizeTimer?.invalidate();sizeTimer=nil
        hoverTools.stop();pet.onMotionPointer=nil
        wakeListener.stop()
        selectionMonitor.stop();regionCapture.cancel();store.companionTranslationRequest.stop()
        callController.stop();callWindow.close()
        cancelQuickDictation()
        performance.stop(); stopLanding(); preferences.previewDesktopClawdSound = nil
        preferences.startClawdCall = nil
        preferences.startComposerCall = nil
        store.cancelClawdMischief(); cancelDrag()
        preferencesObserver = nil; storeObserver = nil; voicePermissionObserver=nil;voicePhaseObserver=nil; timer?.invalidate(); timer = nil; attachmentTimer?.invalidate(); attachmentTimer = nil; stopWalk(); dockTimer?.invalidate(); dockTimer = nil; pet.cancelClick()
        pet.artwork.onBodyFrame = nil
        preferences.clawdDockAnchorChanged = nil; preferences.resetDesktopClawdPosition = nil
        surface.hide(); surface.model.composer = nil; pet.artwork.stop(); panel.orderOut(nil); savePosition()
        shortcuts?.stop(); shortcuts = nil
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver); workspaceObservers = []
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem); self.statusItem = nil }
    }
}
