import AppKit
import Foundation
import OSLog

/// Answers native tool calls from either backend and owns per-turn window and playback evidence.
@MainActor
final class DesktopToolbox {
    private static let logger = Logger(subsystem: "local.piri.assistant", category: "desktop-tools")
    private let desktop = SharedWindowControl()
    private let readingDesktop = SharedWindowControl()
    private let apps = NativeAppControl()
    private let feedback = DesktopWindowFeedback()
    private let agenda = PiriAgenda()
    private let notes = PiriNotes()
    private let mail = PiriMail()
    private var mailOwner: UUID?
    private let egoBrowser = PiriEgoBrowser()
    let music = PiriAppleMusic(waiting: .shared)
    private var desktopSelectionOwner: UUID?
    private var verifiedPopularOwner: UUID?
    private var failedMusicSelections: Set<UUID> = []
    /// Record only inputs that may actually have been delivered. A known
    /// not-sent result never puts the window or the turn in this state.
    private struct ReviewWindow: Equatable {
        let id: Int
        let process: pid_t?
    }
    private var actionEvidence: [UUID: CuetActionEvidence] = [:]
    private var inputReviewWindows: [UUID: ReviewWindow] = [:]
    private var silentWebTriedTurns: Set<UUID> = []
    /// Piri never shares the screen; `SharedWindowControl` only needs an idle instance.
    private let share = ScreenShare()

    /// Whether the Piri panel is on screen, so physical input can cloak it briefly.
    var desktopEnabled: () -> Bool = { true }
    var localReminders = PiriCuetReminders.shared
    var systemNowPlaying: (@escaping @MainActor () -> Bool) async -> PiriSystemNowPlaying.Track? = PiriSystemNowPlaying.snapshot
    var canPlayWaitingFeedback: () -> Bool = { true }
    var defaultImages: () -> Bool = { true }
    var orbScreenPoint: () -> CGPoint? {
        get { feedback.orbScreenPoint }
        set { feedback.orbScreenPoint = newValue }
    }
    var windowHaloEnabled: () -> Bool {
        get { feedback.isEnabled }
        set { feedback.isEnabled = newValue }
    }
    var haloGlowIntensity: () -> Float {
        get { feedback.glowIntensity }
        set { feedback.glowIntensity = newValue }
    }

    func clearWindowHalo(immediate: Bool = false) {
        feedback.clear(immediate: immediate)
    }

    func visibleWritingContext(in binding: PiriVoiceWriteback.WindowBinding, owner: UUID,
                               valid: @escaping () -> Bool) async -> String? {
        guard valid(), desktopEnabled(), binding == PiriVoiceWriteback.captureWindowBinding(),
              let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == binding.process,
              let windowID = try? readingDesktop.pinWindow(binding.window.reference, in: app) else { return nil }
        let observation = try? await readingDesktop.observe(share, owner: owner, mode: .automatic,
                                                            includeImages: false, readText: true,
                                                            requiredWindowID: windowID, valid: valid)
        guard valid(), binding == PiriVoiceWriteback.captureWindowBinding() else { return nil }
        return observation?.readingText
    }

    func scrollWindow(_ intent: CuetScrollIntent, in binding: PiriVoiceWriteback.WindowBinding,
                      owner: UUID, request: String, valid: @escaping () -> Bool) async -> PiToolResult {
        guard valid(), desktopEnabled(), binding == PiriVoiceWriteback.captureWindowBinding(),
              let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == binding.process,
              let window = try? desktop.pinWindow(binding.window.reference, in: app),
              DesktopWindowFeedback.primaryWindowID(for: binding.process) == window else {
            return .init(text: "原窗口已变化，没有滚动。", ok: false)
        }
        // Use the same target, lease, readback and cancellation as model input.
        let args: [String: Any] = ["kind": "scroll", "direction": intent.up ? "up" : "down",
            "scope": "foreground", "window_id": window, "read_text": intent.inspect, "include_images": false]
        return await handle("desktop_action", args, owner: owner, request: request, foreground: app) {
            valid() && self.desktopEnabled() && !app.isTerminated &&
                NSWorkspace.shared.frontmostApplication?.processIdentifier == binding.process
        }
    }

    /// One explicit action, one fresh native snapshot and one read-only receipt.
    /// nil means no control could be bound, before any dispatch. A named
    /// request can still go to Pi to inspect custom UI in the original window.
    func clickControl(_ intent: PiriDesktopClickIntent, in binding: PiriVoiceWriteback.WindowBinding,
                      region: CGRect?, owner: UUID, valid: @escaping () -> Bool) async -> PiToolResult? {
        let bound = { valid() && self.desktopEnabled() && PiriVoiceWriteback.captureWindowBinding() == binding }
        let current = { valid() && self.desktopEnabled() &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == binding.process }
        guard bound(), let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == binding.process else {
            return .init(text: "原窗口已变化，没有点击。", ok: false)
        }
        var dispatching = false
        do {
            let window = try desktop.pinWindow(binding.window.reference, in: app)
            let observation = try? await desktop.observe(share, owner: owner, mode: .accessibility,
                includeImages: false, includeMenus: false, requiredWindowID: window, valid: valid)
            guard bound(), let observation, let item = desktop.directControl(intent, observation: observation, owner: owner, region: region),
                  PiriVoiceWriteback.verifiesControl(item.label, rect: item.bounds, in: binding) else {
                if case .named = intent, region == nil, bound() {
                    desktopSelectionOwner = owner
                    return nil
                }
                return .init(text: "没有在原窗口确认唯一可点击的「\(intent.description)」，未发送点击。", ok: false)
            }
            feedback.show(pid: binding.process, windowID: window, owner: owner)
            let before = desktop.evidence(for: owner)
            dispatching = true
            let receipt = try await desktop.perform(["kind": "click", "element": item.id,
                "observation": observation.id.uuidString], share: share, owner: owner, sharedAllowed: { false }, valid: current)
            guard !receipt.reusedActivation else { return .init(text: receipt.text, ok: receipt.fullyDispatched) }
            guard receipt.fullyDispatched else {
                return .init(text: "点击送达情况不明，未重复操作。", ok: false, desktopInputNeedsReview: true, evidence: .uncertain)
            }
            feedback.pulseAction(atQuartzPoint: CGPoint(x: item.bounds.midX, y: item.bounds.midY), strength: 0.92)
            let after = try? await desktop.observe(share, owner: owner, mode: .accessibility,
                includeImages: false, includeMenus: false, requiredWindowID: window, valid: valid)
            let evidence = receipt.verified ?? actionEvidence[owner, default: .init()].record(before: before,
                after: after == nil ? nil : desktop.evidence(for: owner), dispatched: true)
            let summary = evidence == .verified ? "已点击「\(item.label)」，控件状态已核实。" : "已向「\(item.label)」发送点击。"
            return .init(text: summary, desktopWindow: PiriDesktopWindow(app: app, windowID: window),
                         desktopReadbackCompleted: after != nil, evidence: evidence)
        } catch {
            if dispatching && error is CancellationError {
                return .init(text: "未能确认点击结果，未重复操作。" + error.localizedDescription,
                             ok: false, desktopInputNeedsReview: true, evidence: .uncertain)
            }
            return .init(text: "未发送点击。" + error.localizedDescription, ok: false)
        }
    }

    /// Lets brief desktop operations finish the window-edge acknowledgment before fading out.
    func finishTurn(_ owner: UUID) {
        actionEvidence[owner] = nil
        inputReviewWindows.removeValue(forKey: owner)
        clearMailEvidence(owner)
        PiriOperationFeedback.shared.cancel(owner: owner)
        egoBrowser.endTurn(owner)
        failedMusicSelections.remove(owner)
        silentWebTriedTurns.remove(owner)
        feedback.finish(owner: owner)
        if desktopSelectionOwner == owner { desktopSelectionOwner = nil }
        if verifiedPopularOwner == owner { verifiedPopularOwner = nil }
        desktop.clearTurn(owner: owner)
    }

    func endTurn(_ owner: UUID) {
        CuetActionCursor.shared.cancel(owner: owner)
        actionEvidence[owner] = nil
        inputReviewWindows.removeValue(forKey: owner)
        clearMailEvidence(owner)
        PiriOperationFeedback.shared.cancel(owner: owner)
        egoBrowser.endTurn(owner)
        failedMusicSelections.remove(owner)
        silentWebTriedTurns.remove(owner)
        feedback.clear(owner: owner)
        if desktopSelectionOwner == owner { desktopSelectionOwner = nil }
        if verifiedPopularOwner == owner { verifiedPopularOwner = nil }
        desktop.clearTurn(owner: owner)
    }

    func reset() {
        CuetActionCursor.shared.cancel()
        actionEvidence.removeAll()
        inputReviewWindows.removeAll()
        mailOwner = nil
        mail.clearEvidence()
        egoBrowser.reset()
        failedMusicSelections.removeAll()
        silentWebTriedTurns.removeAll()
        desktopSelectionOwner = nil
        verifiedPopularOwner = nil
        feedback.clear(immediate: true)
        desktop.clear()
        readingDesktop.clear()
    }

    private func clearMailEvidence(_ owner: UUID) {
        guard mailOwner == owner else { return }
        mailOwner = nil
        mail.clearEvidence()
    }

    func handle(_ name: String, _ args: [String: Any], owner: UUID, request: String,
                foreground: NSRunningApplication? = nil, musicPlayer: PiriMusicRouting.Player? = nil,
                previousWindow: PiriDesktopWindow? = nil,
                answerLanguage: String? = nil,
                reminderScope: PiriCuetReminders.Scope? = nil,
                valid: @escaping () -> Bool) async -> PiToolResult {
        if let reply = actionEvidence[owner]?.stopped, valid() {
            return .init(text: reply, completedTurnReply: reply, evidence: .withheld)
        }
        let previous = desktop.observationID(for: owner)
        var result = await handleTool(name, args, owner: owner, request: request, foreground: foreground,
                                      musicPlayer: musicPlayer, previousWindow: previousWindow,
                                      answerLanguage: answerLanguage, reminderScope: reminderScope, valid: valid)
        let current = desktop.observationID(for: owner)
        if current != previous { result.desktopFrameChange = current == nil ? .invalidated : .replaced }
        if result.ok, result.musicDestinationChange == nil, current != nil, current != previous,
           let musicPlayer, musicPlayer != .apple,
           PiriMusicRouting.player(forBundleID: desktop.selectedBundleID) == musicPlayer {
            result.musicDestinationChange = .opened(musicPlayer)
        }
        if let evidence = result.evidence {
            Self.logger.notice("native receipt tool=\(name, privacy: .public) outcome=\(evidence.rawValue, privacy: .public) frame=\(result.desktopFrameChange.rawValue, privacy: .public)")
        }
        if PiriToolCatalog.foregroundInteractionTools.contains(name) {
            Self.logger.info("tool=\(name, privacy: .public) evidence=\(result.desktopFrameChange.rawValue, privacy: .public) ok=\(result.ok) window=\(result.desktopWindow?.windowID ?? 0) details=\(result.text.prefix(200), privacy: .private)")
        }
        return result
    }

    private func handleTool(_ name: String, _ args: [String: Any], owner: UUID, request: String,
                            foreground: NSRunningApplication?, musicPlayer: PiriMusicRouting.Player?,
                            previousWindow: PiriDesktopWindow?, answerLanguage: String?,
                            reminderScope: PiriCuetReminders.Scope? = nil,
                            preparingInput: Bool = false,
                            valid: @escaping () -> Bool) async -> PiToolResult {
        guard valid() else { return .init(text: "请求已过期。", ok: false) }
        let images = args["include_images"] as? Bool ?? defaultImages()
        if ["desktop_app", "desktop_observe", "desktop_action", "media_playback", "local_files"].contains(name), !desktopEnabled() {
            return .init(text: "用户在 Plaude 设置中关闭了桌面操控。", ok: false)
        }
        lazy var trackIntent = PiriMusicRouting.singleTrack(in: request)
        lazy var playbackLookup = PiriMusicRouting.refersToPlayback(request)
        lazy var foregroundPlayer = PiriMusicRouting.player(forBundleID: foreground?.bundleIdentifier)
        lazy var selectedProvider = musicPlayer ?? PiriMusicRouting.requestedPlayer(in: request, foreground: foregroundPlayer)
            ?? (PiriMusicRouting.usesForegroundForTrackSelection(trackIntent, request: request) ? foregroundPlayer : nil)
            ?? (playbackLookup ? foregroundPlayer : nil)
        lazy var playlistProvider = PiriMusicRouting.desktopPlaylistPlayer(in: request)
        lazy var desktopMusicPlayer: PiriMusicRouting.Player? = {
            if let playlistProvider { return playlistProvider }
            guard let selectedProvider, selectedProvider != .apple,
                  trackIntent != nil || PiriMusicRouting.songQuery(in: request) != nil else { return nil }
            return selectedProvider
        }()
        lazy var explicitOpenPlan = requestedOpenPlan(request)
        lazy var windowOnly = !PiriDesktopRoute.isSequence(request) && (NativeAppControl.openRequestName(request).map {
            PiriMusicRouting.player(forAppName: $0) != nil || explicitOpenPlan != nil
        } ?? false)
        let canWait = canPlayWaitingFeedback() && ["desktop_app", "desktop_observe", "desktop_action", "web_search", "web_extract", "ego_browser",
                       "open_url", "run_shortcut", "system_setting", "weather", "calendar", "reminders", "timer",
                       "native_app", "maps", "notes", "photos", "local_files", "communication", "mail", "mac_controls"].contains(name) && music.state?.isPlaying != true
        let wait = canWait ? PiriOperationFeedback.shared.begin(owner: owner) { self.canPlayWaitingFeedback() && valid() } : nil
        defer { PiriOperationFeedback.shared.finish(wait) }
        do {
            switch name {
            case "desktop_observe":
                let explicitWindowID = args["window_id"] as? Int
                var windowID = explicitWindowID
                let appName = (args["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let suppliedApp = appName.flatMap { $0.isEmpty ? nil : $0 }
                let selectedScope = (args["scope"] as? String).flatMap(PiriDesktopScope.init(rawValue:))
                let scope = suppliedApp != nil && PiriDesktopRoute.isSequence(request)
                    ? selectedScope : PiriDesktopScope.requested(in: request) ?? selectedScope
                if let suppliedApp,
                   let namedPlayer = PiriMusicRouting.player(forAppName: suppliedApp),
                   let refusal = observationRefusal(namedPlayer, selected: selectedProvider) { return refusal }
                let namedApp = desktopMusicPlayer?.title ?? suppliedApp
                let targetApp: NSRunningApplication?
                let reuseMusicWindow = suppliedApp == nil && scope == nil && desktopSelectionOwner != owner
                    && selectedProvider != nil && PiriMusicRouting.player(forBundleID: previousWindow?.bundleID) == selectedProvider
                    && previousWindow?.application != nil
                if scope == .conversation || reuseMusicWindow {
                    guard let previousWindow, let application = previousWindow.application else {
                        return .init(text: "本对话上次核对的窗口所属进程已退出，或本对话还没有核对过窗口。请明确要查看的应用。", ok: false)
                    }
                    if let suppliedApp, try apps.runningApplication(named: suppliedApp).processIdentifier != previousWindow.pid {
                        return .init(text: "给出的应用与本对话上次核对的窗口不一致。请明确要查看的窗口。", ok: false)
                    }
                    if let windowID, windowID != previousWindow.windowID {
                        return .init(text: "给出的窗口编号与本对话上次核对的窗口不一致。", ok: false)
                    }
                    targetApp = application
                    windowID = previousWindow.windowID
                } else if scope == .foreground {
                    let current = foreground.flatMap { $0.isTerminated ? nil : $0 } ?? PiriCurrentMedia.foreground
                    if let suppliedApp, let current,
                       try apps.runningApplication(named: suppliedApp).processIdentifier != current.processIdentifier {
                        return .init(text: "给出的应用与本轮前台应用不一致。请使用前台窗口，或仅指定要操作的 App。", ok: false)
                    }
                    targetApp = current
                } else if let windowID, suppliedApp == nil, let application = Self.application(owning: windowID) {
                    targetApp = application
                } else if let desktopMusicPlayer {
                    targetApp = try? observationApplication(named: nil, owner: owner, foreground: foreground,
                                                           provider: desktopMusicPlayer)
                    if targetApp == nil || targetApp?.isHidden == true {
                        let plan = try apps.plan(action: "open", name: desktopMusicPlayer.title)
                        return try await performApp(plan, owner: owner, observe: true, images: images,
                                                    request: request, valid: valid)
                    }
                } else {
                    targetApp = try observationApplication(named: namedApp, owner: owner, foreground: foreground,
                                                           provider: selectedProvider)
                }
                let player = PiriMusicRouting.player(forBundleID: targetApp?.bundleIdentifier ?? desktop.selectedBundleID)
                if let player, let refusal = observationRefusal(player, selected: selectedProvider) { return refusal }
                if let targetApp {
                    if targetApp.isHidden, preparingInput {
                        targetApp.unhide()
                    } else if targetApp.isHidden {
                        let name = targetApp.localizedName ?? targetApp.bundleIdentifier ?? "该应用"
                        return .init(text: "「\(name)」的窗口已隐藏。请用 desktop_app 的 open 和 observe=true 恢复原窗口后继续。", ok: false)
                    }
                    if let windowID {
                        let fixed = explicitWindowID != nil || scope == .conversation
                        do {
                            try desktop.pinWindow(id: windowID, in: targetApp, fixed: fixed)
                        } catch where preparingInput {
                            _ = try await desktop.manageWindow(.restore, of: targetApp, windowID: windowID, valid: valid)
                            try desktop.pinWindow(id: windowID, in: targetApp, fixed: fixed)
                        }
                    } else if scope == .foreground || desktopSelectionOwner != owner {
                        try desktop.selectCurrentWindow(in: targetApp)
                    } else {
                        try desktop.select(targetApp)
                    }
                    desktopSelectionOwner = owner
                    feedback.showApplication(targetApp, owner: owner)
                } else {
                    return .init(text: windowID != nil ? "按窗口编号观察时，请同时提供窗口所属应用。"
                        : "没有匹配本轮的前台窗口。请提供要查看的应用。", ok: false)
                }
                if !preparingInput, windowID == nil, needsPopularNavigation(request, owner: owner) {
                    return try await enterBilibiliPopular(request: request, owner: owner, images: images, valid: valid)
                }
                let mode = (args["mode"] as? String).flatMap(SharedWindowControl.ObservationMode.init(rawValue:))
                let observation = try await desktop.observe(
                    share, owner: owner, vision: args["vision"] as? Bool == true, mode: mode,
                    includeImages: images, waitForWindow: preparingInput || desktopMusicPlayer != nil,
                    readText: args["read_text"] as? Bool == true, preferControls: preparingInput,
                    requiredWindowID: windowID, valid: valid)
                return result(observation, owner: owner)

            case "desktop_app":
                guard let action = args["action"] as? String else {
                    return .init(text: "缺少应用操作类型。", ok: false)
                }
                if playbackLookup, !["list_running", "list_windows"].contains(action) { return Self.readOnlyPlayback }
                let app = (args["app"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if action == "list_windows" {
                    let bundleID = app.isEmpty ? nil : try apps.resolveURL(named: app).bundleID
                    let windows = try await desktop.listWindows(app: bundleID, valid: valid)
                    return .init(text: Self.describeWindows(windows))
                }
                if ["maximize", "resize", "move", "minimize", "restore"].contains(action) {
                    guard let plan = requestedWindowPlan(request, foreground: foreground),
                          plan.windowOperation?.toolAction == action else {
                        return .init(text: "本轮需要明确指定要进行的窗口操作和应用或当前窗口。", ok: false)
                    }
                    if !app.isEmpty {
                        let named = try apps.resolveURL(named: app)
                        guard named.bundleID == plan.target.bundleID else {
                            return .init(text: "本轮窗口目标是「\(plan.target.name)」。", ok: false)
                        }
                    }
                    if let expected = plan.windowID, let supplied = args["window_id"] as? Int, expected != supplied {
                        return .init(text: "本轮指定的窗口编号是 \(expected)。", ok: false)
                    }
                    return try await performApp(plan, owner: owner, observe: args["observe"] as? Bool == true,
                                                images: images, request: request, windowID: args["window_id"] as? Int,
                                                valid: valid)
                }
                if action != "list_running", app.isEmpty {
                    return .init(text: "缺少应用名称或 Bundle ID。", ok: false)
                }
                if action == "quit", !Self.requestsQuit(request) {
                    return .init(text: "退出应用需要用户本轮明确要求退出或关闭该应用。", ok: false)
                }
                if action == "hide", !Self.requestsHide(request) {
                    return .init(text: "请保持目标窗口可见，在当前桌面窗口继续操作。", ok: false)
                }
                let destination = args["destination"] as? String
                let plan: NativeAppControl.Plan
                if let desktopMusicPlayer, action == "open" || action == "activate" {
                    plan = try apps.plan(action: "open", name: desktopMusicPlayer.title)
                } else {
                    plan = try apps.plan(action: action, name: app, destination: destination)
                }
                if ["open", "activate"].contains(action), let expected = explicitOpenPlan,
                   plan.target.bundleID != expected.target.bundleID {
                    return appTargetMismatch(expected.target)
                }
                let player = PiriMusicRouting.player(forBundleID: plan.target.bundleID)
                let explicitlyQuittingPlayer = action == "quit" && (
                    player.map { PiriMusicRouting.explicitlyQuits($0, in: request) } == true
                    || NativeAppControl.quitRequestName(request) != nil
                )
                let nonPlaybackManagement = ["create_shortcut", "reveal", "hide", "list_running"].contains(action)
                let explicitlyOpeningApp = ["open", "activate"].contains(action) && explicitOpenPlan != nil
                if let player, !explicitlyQuittingPlayer, !explicitlyOpeningApp, !nonPlaybackManagement,
                   let refusal = playerRefusal(player, selected: selectedProvider) {
                    return refusal
                }
                if player == .apple, !explicitlyQuittingPlayer, !explicitlyOpeningApp, !nonPlaybackManagement,
                   !PiriMusicRouting.explicitlyOpensMusicWindow(request) {
                    return Self.useNativeMusic
                }
                if action == "quit" || action == "hide" { feedback.clear(owner: owner) }
                return try await performApp(plan, owner: owner,
                                            observe: args["observe"] as? Bool == true
                                                || desktopMusicPlayer != nil && (action == "open" || action == "activate"),
                                            images: images, request: request, valid: valid)

            case "desktop_action":
                if playbackLookup { return Self.readOnlyPlayback }
                if windowOnly { return Self.appOpenOnly }
                if let review = inputReviewWindows[owner] {
                    // A model retry is an opportunity to recover the missing
                    // evidence. Never turn it into a second dispatch.
                    if desktop.selectedApplication?.processIdentifier == review.process,
                       desktopSelectionOwner == owner {
                        var readback = await observeAfter("上次输入已尝试，本次只核对原窗口，未重复操作。", owner: owner,
                            images: images, request: request, requiredWindowID: review.id, valid: valid)
                        readback.desktopInputNeedsReview = inputReviewWindows[owner] != nil
                        readback.ok = !readback.desktopInputNeedsReview
                        readback.evidence = .withheld
                        return readback
                    }
                    return .init(text: "上次输入尚未核实，请先读取原窗口（window_id: \(review.id)）。",
                                 ok: false, desktopInputNeedsReview: true, evidence: .uncertain)
                }
                let canBindLabel = PiriToolCatalog.usesFreshDesktopLabel(args)
                let freshTarget = canBindLabel || PiriToolCatalog.usesFreshScroll(args)
                let hasTargetOptions = ["app", "window_id", "scope"].contains { args[$0] != nil }
                if hasTargetOptions && !freshTarget {
                    // A repeated app name or window ID is a constraint on the
                    // latest frame, not a request to discard its element IDs.
                    guard let pid = desktop.observedProcessID(for: owner),
                          let id = desktop.observedWindowID(for: owner),
                          args["window_id"] == nil || args["window_id"] as? Int == id,
                          args["app"] == nil || (args["app"] as? String).flatMap({
                              try? apps.runningApplication(named: $0).processIdentifier
                          }) == pid,
                          args["scope"] == nil ||
                            (args["scope"] as? String == "foreground" && foreground?.processIdentifier == pid) ||
                            (args["scope"] as? String == "conversation" && previousWindow?.application?.processIdentifier == pid &&
                             previousWindow?.windowID == id) else {
                        return .init(text: "目标与本轮最新窗口不一致。请先读取指定窗口再使用其控件和坐标。", ok: false, evidence: .relocate)
                    }
                }
                if freshTarget, hasTargetOptions || desktop.observationID(for: owner) == nil {
                    let targetOptions = args.filter { ["app", "window_id", "scope"].contains($0.key) }
                        .merging(["include_images": images]) { first, _ in first }
                    let observed = await handleTool("desktop_observe", targetOptions, owner: owner,
                        request: request, foreground: foreground, musicPlayer: musicPlayer,
                        previousWindow: previousWindow, answerLanguage: answerLanguage,
                        preparingInput: true, valid: valid)
                    guard observed.ok, desktop.observationID(for: owner) != nil else { return observed }
                }
                if let desktopMusicPlayer,
                   PiriMusicRouting.player(forBundleID: desktop.selectedBundleID) != desktopMusicPlayer {
                    return playerMismatch(desktopMusicPlayer)
                }
                if let player = PiriMusicRouting.player(forBundleID: desktop.selectedBundleID),
                   let refusal = observationRefusal(player, selected: selectedProvider) {
                    return refusal
                }
                var input = args
                let doubleClick = args["kind"] as? String == "double_click"
                if doubleClick { input["kind"] = "click" }
                let kind = args["kind"] as? String ?? ""
                let trackTitle = (args["track_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let trackArtist = (args["track_artist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let before = desktop.evidence(for: owner)
                let attemptedProcess = desktop.observedProcessID(for: owner)
                let receipt: SharedWindowControl.ActionReceipt
                do {
                    let observedWindow = desktop.observedWindowID(for: owner)
                    do {
                        receipt = try await desktop.perform(
                            input, share: share, owner: owner, sharedAllowed: { false },
                            clickCount: doubleClick ? 2 : 1, valid: valid)
                    } catch let failure as SharedWindowControl.Failure where failure.needsVisualLabelLookup && canBindLabel && desktopSelectionOwner == owner {
                        guard let observedWindow else { throw failure }
                        // The native executor has not posted an event. Look up the same label
                        // on the same window once, using OCR for custom controls missing from AX.
                        let refreshed = try await desktop.observe(share, owner: owner, mode: .automatic, includeImages: images,
                            readText: true, requiredWindowID: observedWindow, valid: valid)
                        guard valid(), refreshed.windowID == observedWindow else { throw failure }
                        do {
                            receipt = try await desktop.perform(
                                input, share: share, owner: owner, sharedAllowed: { false },
                                clickCount: doubleClick ? 2 : 1, valid: valid)
                        } catch let retryFailure as SharedWindowControl.Failure where !retryFailure.requiresFreshObservation {
                            // Keep the freshly OCR'd observation visible so the model can pick an exact
                            // index or coordinate instead of losing the frame on a failed label lookup.
                            var retry = result(refreshed, owner: owner, prefix: retryFailure.localizedDescription + "\n", ok: false)
                            if retryFailure.needsVisualLabelLookup || retryFailure.unresolvedLabel { retry.evidence = .relocate }
                            return retry
                        }
                    }
                } catch let failure as SharedWindowControl.Failure where failure.requiresFreshObservation && desktopSelectionOwner == owner {
                    var recovery = await observeAfter(failure.localizedDescription + " 本次输入未发送。", owner: owner,
                                              images: images, request: request, mode: .automatic,
                                              readText: args["read_text"] as? Bool == true, ok: false, valid: valid)
                    recovery.evidence = .relocate
                    return recovery
                } catch let failure as SharedWindowControl.Failure where failure.unresolvedLabel {
                    return .init(text: failure.localizedDescription, ok: false, evidence: .relocate)
                }
                if receipt.reusedActivation {
                    if let verified = receipt.verified { return .init(text: receipt.text, evidence: verified) }
                    return actionEvidence[owner, default: .init()].suppressed(request: request)
                }
                if let point = receipt.pointerLocation {
                    feedback.pulseAction(atQuartzPoint: point, strength: 1.0)
                } else {
                    feedback.pulseAction(strength: 0.85)
                }
                if !receipt.fullyDispatched {
                    inputReviewWindows[owner] = ReviewWindow(id: receipt.windowID,
                        process: attemptedProcess)
                }
                func checked(_ result: PiToolResult) -> PiToolResult {
                    guard valid() else { return .init(text: "操作已结束。", ok: false) }
                    var checked = result
                    let after = result.desktopWindow == nil ? nil : desktop.evidence(for: owner)
                    let evidence = receipt.verified ?? actionEvidence[owner, default: .init()].record(
                        before: before, after: after, dispatched: receipt.fullyDispatched)
                    checked.evidence = evidence
                    checked.completedTurnReply = actionEvidence[owner, default: .init()].settle(
                        kind: kind, request: request, receipt: evidence)
                    let path = actionEvidence[owner, default: .init()].progress(kind, evidence)
                    checked.text = path + "\n" + result.text
                    // Failed readback never means the action failed. Freeze new
                    // inputs until a fresh read of this exact target arrives.
                    if after == nil && receipt.verified == nil && checked.completedTurnReply == nil {
                        inputReviewWindows[owner] = ReviewWindow(id: receipt.windowID, process: attemptedProcess)
                        checked.desktopInputNeedsReview = true
                    }
                    return checked
                }
                if receipt.fullyDispatched, doubleClick, trackIntent != nil || PiriMusicRouting.songQuery(in: request) != nil,
                   let app = desktop.selectedApplication, app.bundleIdentifier == PiriDesktopMedia.netEaseID,
                   let title = trackTitle, !title.isEmpty, title.count <= 150,
                   let artist = trackArtist, !artist.isEmpty, artist.count <= 150 {
                    if let result = try await verifyNetEaseTrack(app: app, windowID: receipt.windowID, title: title,
                                                                    artist: artist, english: answerLanguage == "en", valid: valid) {
                        return result
                    }
                    var observed = await observeAfter("已双击曲目行，但底栏尚未核实正在播放所选歌曲；请核对实际状态，勿复点。", owner: owner,
                        images: images, request: request, mode: .automatic,
                        requiredWindowID: receipt.windowID, valid: valid)
                    observed.evidence = .dispatched
                    return observed
                }
                if kind == "scroll" {
                    try await Task.sleep(for: .milliseconds(100))
                    guard valid() else { return .init(text: "已结束本轮操作。", ok: false) }
                    let readText = args["read_text"] as? Bool == true
                    let scrollMode: SharedWindowControl.ObservationMode = readText ? .automatic : receipt.observationMode
                    var result = await observeAfter(receipt.text, owner: owner, images: images, request: request,
                                                    mode: scrollMode, readText: readText,
                                                    requiredWindowID: receipt.windowID,
                                                    ok: receipt.fullyDispatched, valid: valid)
                    result.desktopInputNeedsReview = !receipt.fullyDispatched
                    return checked(result)
                }
                if receipt.fullyDispatched, receipt.verified != nil, args["observe_after"] as? Bool == false {
                    return checked(.init(text: receipt.text))
                }
                if kind == "type", args["submit"] as? Bool == true {
                    try await Task.sleep(for: .milliseconds(180))
                } else if receipt.pointerLocation != nil, ["click", "double_click", "right_click", "press", "type"].contains(kind) {
                    try await Task.sleep(for: .milliseconds(115))
                }
                let mode: SharedWindowControl.ObservationMode = receipt.pointerLocation == nil
                    && receipt.observationMode == .vision ? .automatic : receipt.observationMode
                var observed = await observeAfter(receipt.text, owner: owner, images: images, request: request,
                                                  mode: mode, readText: args["read_text"] as? Bool == true,
                                                  requiredWindowID: receipt.fullyDispatched ? nil : receipt.windowID,
                                                  ok: receipt.fullyDispatched, valid: valid)
                observed.desktopInputNeedsReview = !receipt.fullyDispatched
                return checked(observed)

            case "web_search":
                silentWebTriedTurns.insert(owner)
                return await PiriWebSearch.search(args, request: request, valid: valid)

            case "web_extract":
                silentWebTriedTurns.insert(owner)
                return await PiriWebSearch.extract(args, valid: valid)

            case "ego_browser":
                let egoAction = args["action"] as? String
                if egoAction == "close" {
                    feedback.clear(owner: owner)
                } else if let egoApp = runningEgoBrowser() {
                    feedback.showApplication(egoApp, owner: owner)
                }
                let browserResult = await egoBrowser.handle(
                    args,
                    owner: owner,
                    userRequest: request,
                    silentWebTried: silentWebTriedTurns.contains(owner),
                    valid: valid
                )
                if browserResult.evidence == .reused {
                    return actionEvidence[owner, default: .init()].suppressed(request: request)
                }
                if egoAction != "close", browserResult.ok, let egoApp = runningEgoBrowser() {
                    feedback.showApplication(egoApp, owner: owner, waitForWindow: true, valid: valid)
                    if ["site_search", "search", "search_jd", "open", "navigate", "click", "follow", "fill", "press", "scroll", "select_tab"].contains(egoAction ?? "") {
                        feedback.pulseAction(strength: 0.82)
                    }
                }
                if browserResult.ok, let evidence = browserResult.evidence, let egoAction {
                    var result = browserResult
                    result.completedTurnReply = actionEvidence[owner, default: .init()].settle(
                        kind: egoAction, request: request, receipt: evidence)
                    return result
                }
                return browserResult

            case "open_url":
                guard let raw = args["url"] as? String, let url = URL(string: raw.trimmingCharacters(in: .whitespaces)),
                      let scheme = url.scheme?.lowercased(), ["http", "https", "mailto", "maps"].contains(scheme) else {
                    return .init(text: "只能打开 http(s)、mailto 或 maps 链接。", ok: false)
                }
                let player = PiriMusicRouting.player(forURL: url)
                if player != nil, windowOnly { return Self.appOpenOnly }
                if let player, let refusal = playerRefusal(player, selected: selectedProvider) { return refusal }
                if player == .apple, !PiriMusicRouting.explicitlyOpensMusicPage(request) { return Self.useNativeMusic }
                if let item = PiriAppleMusicCatalog.itemURL(url) {
                    if let refusal = playerRefusal(.apple, selected: selectedProvider) { return refusal }
                    guard PiriMusicRouting.explicitlyOpensMusicPage(request) else { return Self.useNativeMusic }
                    var result = await music.handle(["action": "open_link", "url": item.absoluteString], valid: valid)
                    if result.ok { result.replyCard = .link(item) }
                    return result
                }
                guard NSWorkspace.shared.open(url) else { return .init(text: "macOS 未能打开该链接。", ok: false) }
                let card: PiriReplyCard = if ["http", "https"].contains(scheme) {
                    .link(url)
                } else {
                    .action(.init(title: scheme == "mailto" ? "邮件" : "地图", detail: "已打开",
                                  symbol: scheme == "mailto" ? "envelope" : "map"))
                }
                return .init(text: "已在默认应用中打开 \(url.absoluteString)。", replyCard: card)

            case "run_shortcut":
                return await runShortcut(args)

            case "system_setting":
                return await systemSetting(args)

            case "mac_controls":
                return await PiriMacControls.handle(args, valid: valid) { [weak self] app in
                    self?.feedback.showApplication(app, owner: owner, waitForWindow: true, valid: valid)
                }

            case "communication":
                return await PiriCommunication.handle(args, valid: valid) { [weak self] app in
                    self?.feedback.showApplication(app, owner: owner, waitForWindow: true, valid: valid)
                }

            case "mail":
                if mailOwner != owner {
                    mail.clearEvidence()
                    mailOwner = owner
                }
                return await mail.handle(args, valid: valid)

            case "utilities":
                return PiriUtilities.handle(args, valid: valid)

            case "weather":
                return await PiriWeather.lookup(args, valid: valid)

            case "calendar":
                if ["create", "update"].contains(args["action"] as? String ?? ""),
                   mailOwner == owner || args["source_quote"] != nil {
                    return await agenda.previewMailChange(args, evidence: mailOwner == owner ? mail.readEvidence : nil, valid: valid)
                }
                return await agenda.calendar(args, valid: valid)

            case "reminders":
                return await agenda.reminders(args, valid: valid)

            case "cuet_reminder":
                guard let reminderScope else { return .init(text: "当前对话的提醒来源无法核实。", ok: false) }
                return await localReminders.handle(args, scope: reminderScope, valid: valid)

            case "timer":
                return await PiriSystemTimers.shared.handle(args, valid: valid)

            case "media_playback":
                if windowOnly { return Self.appOpenOnly }
                guard var target = PiriCurrentMedia.Target(rawValue: args["target"] as? String ?? "current") else {
                    return .init(text: "请提供有效的播放器。", ok: false)
                }
                let action = args["action"] as? String
                let namedPlayer = PiriMusicRouting.requestedPlayer(in: request, foreground: foregroundPlayer)
                if target == .current, let namedPlayer {
                    if namedPlayer == .apple {
                        target = .appleMusic
                    } else {
                        return .init(text: "请在明确指定的「\(namedPlayer.title)」中操作，不能改为控制系统当前媒体。", ok: false)
                    }
                }
                if playbackLookup, action != "status" { return Self.readOnlyPlayback }
                if action == "status", target == .current {
                    let track = await systemNowPlaying(valid)
                    guard valid(), !Task.isCancelled else { throw CancellationError() }
                    return PiriSystemNowPlaying.reply(track, language: answerLanguage)
                }
                if target == .current, let transport = PiriSystemNowPlaying.Transport(args) {
                    let result = await PiriSystemNowPlaying.perform(transport, language: answerLanguage, valid: valid)
                    guard valid(), !Task.isCancelled else { throw CancellationError() }
                    if result.ok { feedback.pulseAction(strength: 0.85) }
                    return result
                }
                guard let operation = PiriMediaOperation(args) else {
                    return .init(text: "请提供此播放器支持的操作和有效秒数。", ok: false)
                }
                if let provider = selectedProvider {
                    let designated: PiriCurrentMedia.Target? = switch provider {
                    case .apple: .appleMusic
                    default: nil
                    }
                    guard let designated else {
                        return .init(text: "当前无法验证「\(provider.title)」的播放状态。", ok: false)
                    }
                    guard target == .current || target == designated else { return playerMismatch(provider) }
                    target = designated
                }
                let frontTarget = foreground.flatMap(PiriCurrentMedia.Target.identify)
                if target == .appleMusic || (target == .current && frontTarget == .appleMusic) ||
                    (target == .current && frontTarget == nil && music.state?.isPlaying == true) {
                    return await appleTransport(operation, owner: owner, valid: valid)
                }
                if operation != .status,
                   let mediaApp = try? PiriCurrentMedia.application(for: target, foreground: foreground) {
                    feedback.showApplication(mediaApp, owner: owner)
                }
                let receipt = try await PiriCurrentMedia.perform(operation, target: target, foreground: foreground,
                    windowID: nil, valid: valid)
                guard valid(), !Task.isCancelled else { throw CancellationError() }
                if operation != .status { feedback.pulseAction(strength: 0.85) }
                let status = PiriCurrentMedia.summary(receipt, operation: operation, language: answerLanguage)
                let next = if operation == .status, trackIntent != nil, let provider = selectedProvider, provider != .apple {
                    "\n这项只读取播放状态。继续选曲请读取「\(provider.title)」窗口并操作搜索框或选曲列表。"
                } else { "" }
                return .init(text: status + next,
                             ok: operation != .status || receipt.isPaused != nil || receipt.title != nil,
                             desktopWindow: receipt.desktopPlayback?.window, desktopPlayback: receipt.desktopPlayback)

            case "apple_music":
                if windowOnly { return Self.appOpenOnly }
                if let refusal = playerRefusal(.apple, selected: selectedProvider) { return refusal }
                let action = args["action"] as? String
                if action == "open_link", !PiriMusicRouting.explicitlyOpensMusicPage(request) {
                    return Self.useNativeMusic
                }
                let hasQuery = (args["query"] as? String)?.contains { !$0.isWhitespace } == true
                if failedMusicSelections.contains(owner),
                   (action == "play" && !hasQuery) || action == "resume" || action == "next" || action == "previous" {
                    return Self.retryNamedMusic
                }
                let selected = (action == "play" && hasQuery) || action == "play_item"
                let result = await music.handle(args, owner: owner, valid: valid)
                if selected, valid(), !Task.isCancelled {
                    if result.ok { failedMusicSelections.remove(owner) }
                    else { failedMusicSelections.insert(owner) }
                }
                return result

            case "native_app":
                if let expected = explicitOpenPlan, let key = args["app"] as? String,
                   PiriNativeApps.App(rawValue: key)?.bundleID != expected.target.bundleID {
                    return appTargetMismatch(expected.target)
                }
                if args["app"] as? String == "music" {
                    if let refusal = playerRefusal(.apple, selected: selectedProvider) { return refusal }
                    guard PiriMusicRouting.explicitlyOpensMusicWindow(request) else { return Self.useNativeMusic }
                }
                return await PiriNativeApps.launch(args, valid: valid) { [weak self] app in
                    self?.feedback.showApplication(app, owner: owner, waitForWindow: true, valid: valid)
                }

            case "maps":
                return await PiriNativeApps.maps(args, valid: valid) { [weak self] app in
                    self?.feedback.showApplication(app, owner: owner, waitForWindow: true, valid: valid)
                }

            case "plaude_memory":
                return PlaudeMemory.shared.handle(args, valid: valid)
            case "notes":
                guard PiriNotes.requested(in: request) else {
                    return .init(text: "当前请求未指定 Apple 备忘录。助手记忆请用 plaude_memory。", ok: false)
                }
                return await notes.handle(args, valid: valid)

            case "photos":
                return await PiriPhotos.search(args, valid: valid)

            case "local_files":
                if args["action"] as? String == "trash", !Self.requestsTrash(request) {
                    return .init(text: "移入废纸篓需要用户本轮明确要求删除或移除该项目。", ok: false)
                }
                return await PiriFiles.handle(args, valid: valid)

            default:
                return .init(text: "Plaude 没有启用「\(name)」。", ok: false)
            }
        } catch is CancellationError {
            return .init(text: "操作已取消。", ok: false)
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private func appleTransport(_ operation: PiriMediaOperation, owner: UUID,
                                valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        if operation == .resume, failedMusicSelections.contains(owner) { return Self.retryNamedMusic }
        if case .skip(let delta) = operation {
            await music.refresh()
            guard valid(), !Task.isCancelled, let position = music.state?.position, (position + delta).isFinite else {
                return .init(text: "无法取得当前播放位置。", ok: false)
            }
            let destination = max(0, position + delta)
            return await music.handle(PiriMediaOperation.seek(destination).arguments, owner: owner, valid: valid)
        }
        return await music.handle(operation.arguments, owner: owner, valid: valid)
    }

    private static var retryNamedMusic: PiToolResult {
        .init(text: "指定曲目还未切换。请用目标歌手或曲目名称重试。", ok: false)
    }

    // MARK: Desktop helpers (mirrors Oregairu's ServiceModel call-tool flow)

    func requestedWindowPlan(_ request: String, foreground: NSRunningApplication?) -> NativeAppControl.Plan? {
        guard desktopEnabled(), let intent = NativeAppControl.windowRequest(request),
              let name = intent.appName ?? foreground?.bundleIdentifier else { return nil }
        return try? apps.plan(action: intent.openFirst ? "open" : "activate", name: name, exactName: true,
                              windowOperation: intent.operation, windowID: intent.windowID)
    }

    func requestedOpenPlan(_ request: String) -> NativeAppControl.Plan? {
        guard desktopEnabled(), let name = NativeAppControl.openRequestName(request) else { return nil }
        if let plan = try? apps.plan(action: "open", name: name, exactName: true) { return plan }
        guard name.hasSuffix("吧") || name.hasSuffix("呀") || name.hasSuffix("啦") else { return nil }
        return try? apps.plan(action: "open", name: String(name.dropLast()), exactName: true)
    }

    func requestedQuitPlan(_ request: String) -> NativeAppControl.Plan? {
        guard desktopEnabled(), let name = NativeAppControl.quitRequestName(request) else { return nil }
        if let plan = try? apps.plan(action: "quit", name: name, exactName: true) { return plan }
        guard name.hasSuffix("吧") || name.hasSuffix("呀") || name.hasSuffix("啦") else { return nil }
        return try? apps.plan(action: "quit", name: String(name.dropLast()), exactName: true)
    }

    func openRequestedApp(_ plan: NativeAppControl.Plan, owner: UUID, request: String = "", valid: @escaping () -> Bool) async -> PiToolResult {
        guard desktopEnabled() else { return .init(text: "桌面操控已关闭。", ok: false) }
        do {
            var result = try await performApp(plan, owner: owner, observe: false, images: false, request: request, valid: valid)
            if result.ok, plan.isLaunch, PiriReplyLanguage.detect(in: request) == "en" {
                let name = plan.target.bundleID.lowercased() == "com.apple.music" ? "Apple Music" : plan.target.name
                result.text = "Opened \(name)."
                result.replyCard = .action(.init(title: name, detail: result.text, symbol: "macwindow"))
            }
            return result
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private func performApp(_ plan: NativeAppControl.Plan, owner: UUID, observe: Bool, images: Bool, request: String,
                            windowID: Int? = nil,
                            valid: @escaping () -> Bool) async throws -> PiToolResult {
        let receipt = try await apps.perform(plan, valid: valid)
        guard valid() else { throw CancellationError() }
        let musicChange = plan.musicDestinationChange(after: receipt)
        if let operation = plan.windowOperation, let application = receipt.application {
            let outcome: SharedWindowControl.WindowOperationReceipt
            do {
                outcome = try await desktop.manageWindow(operation, of: application, windowID: plan.windowID ?? windowID,
                                                         valid: valid)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return .init(text: "\(receipt.text)窗口操作未完成。\(error.localizedDescription)",
                             ok: false, musicDestinationChange: musicChange)
            }
            desktopSelectionOwner = owner
            if operation != .minimize {
                feedback.showApplication(application, owner: owner, waitForWindow: false, valid: valid)
            }
            let text = Self.windowOperationText(operation, name: receipt.target.name, outcome: outcome)
            if observe, operation != .minimize {
                var result = await observeAfter(text, owner: owner, images: images, request: request,
                                                requiredWindowID: outcome.windowID, valid: valid)
                result.musicDestinationChange = musicChange
                return result
            }
            return .init(text: text, musicDestinationChange: musicChange,
                         desktopWindow: PiriDesktopWindow(app: application, windowID: outcome.windowID))
        }
        let card: PiriReplyCard?
        if let fileURL = receipt.fileURL, receipt.confirmed {
            card = .files(.init(
                title: "已创建快捷方式",
                detail: fileURL.deletingLastPathComponent().path,
                items: [.init(url: fileURL, isDirectory: false)],
                hasMore: false
            ))
        } else if receipt.confirmed, !receipt.target.bundleID.isEmpty {
            card = .action(.init(title: receipt.target.name, detail: receipt.text, symbol: "macwindow"))
        } else {
            card = nil
        }
        guard let application = receipt.application else {
            if receipt.confirmed, desktop.selectedBundleID == receipt.bundleID { desktop.clear() }
            return .init(text: receipt.text, ok: receipt.confirmed, replyCard: card, musicDestinationChange: musicChange)
        }
        feedback.showApplication(application, owner: owner, waitForWindow: true, valid: valid)
        if PiriMusicRouting.player(forBundleID: receipt.bundleID) == .apple {
            return .init(text: receipt.text, ok: receipt.confirmed, replyCard: card, musicDestinationChange: musicChange)
        }
        try desktop.selectCurrentWindow(in: application)
        desktopSelectionOwner = owner
        if !observe {
            let observation = try? await desktop.observe(share, owner: owner, includeImages: false,
                                                         waitForWindow: true, allowIdentityOnly: true, valid: valid)
            if let observation, valid() { outline(observation, owner: owner) }
            desktop.clearObservation(owner: owner)
            let window = observation.flatMap { PiriDesktopWindow(app: application, windowID: $0.windowID) }
            return .init(text: receipt.text, ok: receipt.confirmed, replyCard: card, musicDestinationChange: musicChange,
                         desktopWindow: window)
        }
        var result: PiToolResult
        if needsPopularNavigation(request, owner: owner) {
            result = try await enterBilibiliPopular(request: request, owner: owner, images: images, valid: valid)
            result.text = receipt.text + "\n" + result.text
        } else {
            result = await observeAfter(receipt.text, owner: owner, images: images, request: request,
                                        waitForWindow: true, valid: valid)
        }
        result.replyCard = card
        result.musicDestinationChange = musicChange
        return result
    }

    private static func describeWindows(_ windows: [SharedWindowControl.WindowListing]) -> String {
        guard !windows.isEmpty else { return "没有找到符合条件的窗口。" }
        return windows.prefix(30).map { window in
            let status = window.minimized ? "，已最小化" : (window.focused ? "，当前选中" : "")
            let bounds = window.bounds
            let geometry = window.minimized ? "" :
                "，\(Int(bounds.width)) × \(Int(bounds.height)) 点，左上角（\(Int(bounds.minX))，\(Int(bounds.minY))）"
            return "• \(window.appName) · \(String(window.title.prefix(120)))（窗口编号 \(window.id)\(status)\(geometry)）"
        }.joined(separator: "\n")
    }

    private static func windowOperationText(_ operation: NativeAppControl.WindowOperation, name: String,
                                            outcome: SharedWindowControl.WindowOperationReceipt) -> String {
        let title = "「\(name)」窗口"
        let bounds = outcome.bounds
        let size = "\(Int(bounds.width.rounded())) × \(Int(bounds.height.rounded()))"
        switch operation {
        case .maximize:
            return outcome.changed ? "已将\(title)放大到当前屏幕的可用区域（\(size) 点）。"
                : "\(title)已铺满当前屏幕的可用区域（\(size) 点）。"
        case .resize:
            return "\(title)尺寸为 \(size) 点。"
        case .move:
            return "\(title)左上角位于（\(Int(bounds.minX.rounded()))，\(Int(bounds.minY.rounded()))）。"
        case .minimize:
            return "\(title)已最小化。"
        case .restore:
            return outcome.changed ? "已恢复\(title)。" : "\(title)当前已恢复。"
        }
    }

    private func needsPopularNavigation(_ request: String, owner: UUID) -> Bool {
        verifiedPopularOwner != owner && desktop.selectedBundleID == PiriBilibiliNavigation.bundleID
            && PiriBilibiliNavigation.requested(in: request)
    }

    private func enterBilibiliPopular(request: String, owner: UUID, images: Bool,
                                      valid: @escaping () -> Bool) async throws -> PiToolResult {
        var usedLabels: Set<String> = []
        for attempt in 0..<6 {
            let frame = try await desktop.observe(share, owner: owner, mode: .automatic, includeImages: images,
                                                  waitForWindow: attempt == 0, readNavigation: true, valid: valid)
            guard let size = frame.imageSize else { break }
            switch PiriBilibiliNavigation.step(in: frame.navigationText, imageSize: size) {
            case .arrived:
                verifiedPopularOwner = owner
                if let title = PiriBilibiliNavigation.requestedTitle(in: request) {
                    return try await openBilibiliPopularVideo(title, in: frame, owner: owner, images: images, valid: valid)
                }
                if !images {
                    let readable = try await desktop.observe(share, owner: owner, mode: .automatic, includeImages: false,
                                                             readText: true, requiredWindowID: frame.windowID, valid: valid)
                    return result(readable, owner: owner, prefix: PiriBilibiliNavigation.confirmed + "\n")
                }
                return result(frame, owner: owner, prefix: PiriBilibiliNavigation.confirmed + "\n")
            case .click(let label) where usedLabels.insert(label.text).inserted:
                let click = try await desktop.perform(
                    ["observation": frame.id.uuidString, "kind": "click", "x": Double(label.x), "y": Double(label.y)],
                    share: share, owner: owner, sharedAllowed: { false }, valid: valid
                )
                guard click.fullyDispatched else {
                    return .init(text: click.text + "\n请先核对导航结果，再选择视频。", ok: false)
                }
                try await Task.sleep(for: .milliseconds(180))
            case .click, .waitForLabels:
                try await Task.sleep(for: .milliseconds(140))
            }
        }
        return .init(text: "当前还没核对到「综合热门」「每周必看」等标签。请重新观察哔哩哔哩窗口，确认进入首页顶部的「热门」后再选择视频。", ok: false)
    }

    private func openBilibiliPopularVideo(_ title: String, in popular: SharedWindowControl.Observation,
                                           owner: UUID, images: Bool, valid: @escaping () -> Bool) async throws -> PiToolResult {
        let frame = try await desktop.observe(share, owner: owner, mode: .vision, includeImages: images,
                                              readText: true, requiredWindowID: popular.windowID, valid: valid)
        guard let size = frame.imageSize, let label = PiriBilibiliNavigation.titleAnchor(title, in: frame.readingLines, imageSize: size) else {
            return result(frame, owner: owner, prefix: PiriBilibiliNavigation.confirmed
                          + "\n未在这一屏定位到唯一的「\(title)」文字锚点。可依据当前热门列表中的完整卡片定位。\n")
        }
        let click = try await desktop.perform(
            ["observation": frame.id.uuidString, "kind": "click", "x": Double(label.x), "y": Double(label.y)],
            share: share, owner: owner, sharedAllowed: { false }, valid: valid
        )
        try await Task.sleep(for: .milliseconds(180))
        let prefix = "已在「热门」列表点选与「\(title)」完全匹配的标题。请从接下来这张播放器画面核对标题和拇指图标；无须回到列表。"
        return await observeAfter(prefix + "\n" + click.text, owner: owner, images: images, request: "",
                                  waitForWindow: true, mode: images ? .vision : .automatic,
                                  ok: click.fullyDispatched, valid: valid)
    }

    private func observationApplication(named name: String?, owner: UUID, foreground: NSRunningApplication?,
                                        provider: PiriMusicRouting.Player?) throws -> NSRunningApplication? {
        if let name, !name.isEmpty { return try apps.runningApplication(named: name) }
        let current = foreground.flatMap { $0.isTerminated ? nil : $0 } ?? PiriCurrentMedia.foreground
        let selected = desktop.selectedApplication
        if let provider, provider != .apple {
            if let selected, desktopSelectionOwner == owner,
               PiriMusicRouting.player(forBundleID: selected.bundleIdentifier) == provider { return selected }
            if let current, PiriMusicRouting.player(forBundleID: current.bundleIdentifier) == provider { return current }
            for id in provider.bundleIDs {
                if let running = try? apps.runningApplication(named: id) { return running }
            }
            return try apps.runningApplication(named: provider.title)
        }
        return desktopSelectionOwner == owner ? selected ?? current : current
    }

    private static func application(owning windowID: Int) -> NSRunningApplication? {
        guard let id = CGWindowID(exactly: windowID), id != kCGNullWindowID,
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
              let window = windows.first(where: { ($0[kCGWindowNumber as String] as? Int) == windowID }),
              let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              pid != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return nil }
        return app
    }

    private func outline(_ observation: SharedWindowControl.Observation, owner: UUID) {
        feedback.show(pid: observation.processIdentifier, windowID: observation.windowID, owner: owner)
    }

    private func runningEgoBrowser() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.citrolabs.ego.lite")
            .first(where: { !$0.isTerminated })
    }

    private func result(_ observation: SharedWindowControl.Observation, owner: UUID, prefix: String = "",
                        ok: Bool = true) -> PiToolResult {
        let clearedReview: Bool
        if let review = inputReviewWindows[owner], review.id == observation.windowID,
           review.process.map({ $0 == observation.processIdentifier }) ?? true {
            inputReviewWindows.removeValue(forKey: owner)
            clearedReview = true
        } else {
            clearedReview = false
        }
        outline(observation, owner: owner)
        let window = NSRunningApplication(processIdentifier: observation.processIdentifier)
            .flatMap { PiriDesktopWindow(app: $0, windowID: observation.windowID) }
        return .init(text: prefix + "【当前窗口画面】\n" + observation.text, image: observation.image, ok: ok,
                     desktopWindow: window, desktopReadbackCompleted: clearedReview)
    }

    /// Match the exact selection against the player bar, never against search-result text.
    private func verifyNetEaseTrack(app: NSRunningApplication, windowID: Int, title: String, artist: String,
                                    english: Bool, valid: @escaping @MainActor () -> Bool) async throws -> PiToolResult? {
        for wait in [180, 280] {
            try await Task.sleep(for: .milliseconds(wait))
            guard valid() else { throw CancellationError() }
            if let playback = await PiriDesktopMedia.netEasePlayback(in: app, windowID: windowID, valid: valid),
               let track = playback.playingTrack, track.matches(title: title, artist: artist) {
                let message = english
                    ? "Playing “\(track.title)” by \(track.artist) in NetEase Music."
                    : "网易云音乐正在播放《\(track.title)》，歌手是\(track.artist)。"
                return .init(text: message, completedTurnReply: message,
                             desktopWindow: .init(app: app, windowID: windowID), evidence: .verified)
            }
        }
        return nil
    }

    private func observeAfter(_ receipt: String, owner: UUID, images: Bool, request: String, waitForWindow: Bool = false,
                              mode: SharedWindowControl.ObservationMode? = nil, readText: Bool = false,
                              requiredWindowID: Int? = nil, ok: Bool = true,
                              valid: @escaping () -> Bool) async -> PiToolResult {
        do {
            let observation = try await desktop.observe(share, owner: owner, mode: mode, includeImages: images,
                                                        waitForWindow: waitForWindow,
                                                        readText: readText,
                                                        requiredWindowID: requiredWindowID,
                                                        valid: valid)
            return result(observation, owner: owner, prefix: receipt + "\n", ok: ok)
        } catch {
            // Only retry the read. No action or stale index is replayed.
            if valid(), !Task.isCancelled, mode != .accessibility, AXIsProcessTrusted(),
               let retry = try? await desktop.observe(share, owner: owner, mode: .accessibility,
                   includeImages: false, includeMenus: false, requiredWindowID: requiredWindowID, valid: valid) {
                return result(retry, owner: owner, prefix: receipt + "\n", ok: ok)
            }
            return .init(text: receipt + "\n后续观察未完成。\(error.localizedDescription) 请重新观察并核对当前状态。", ok: ok)
        }
    }

    static func requestsQuit(_ text: String) -> Bool {
        text.range(of: #"退出|关掉|关闭|关了|关一下|退掉|退了|停掉|结束|杀掉|quit|close|exit|terminate"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func requestsHide(_ text: String) -> Bool {
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let verb = #"隐[藏匿]|隱藏|\bhide\b"#
        let negation = #"(?:别|不要|不用|禁止|勿|\b(?:don't|do not|never)\b)[^，。；,.!?]{0,24}"#
        return text.range(of: verb, options: options) != nil
            && text.range(of: negation + "(?:" + verb + ")", options: options) == nil
    }

    static func requestsTrash(_ text: String) -> Bool {
        text.range(of: #"删除|删掉|删了|移入废纸篓|移到废纸篓|扔掉|移除|delete|remove|trash"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func playerRefusal(_ player: PiriMusicRouting.Player,
                               selected provider: PiriMusicRouting.Player?) -> PiToolResult? {
        if let provider { return player == provider ? nil : playerMismatch(provider) }
        if player == .apple { return nil }
        return .init(text: "请按用户本轮指定的应用或播放器操作。当前请求没有指定「\(player.title)」。", ok: false)
    }

    private func observationRefusal(_ player: PiriMusicRouting.Player,
                                    selected: PiriMusicRouting.Player?) -> PiToolResult? {
        guard selected != nil else { return nil }
        if let refusal = playerRefusal(player, selected: selected) { return refusal }
        if player == .apple { return Self.useNativeMusic }
        return nil
    }

    private func playerMismatch(_ selected: PiriMusicRouting.Player) -> PiToolResult {
        let guidance = "请使用该服务对应的播放工具。"
        return .init(text: "用户本轮指定「\(selected.title)」。\(guidance)", ok: false)
    }

    private static var useNativeMusic: PiToolResult {
        .init(text: "Apple Music 的播放和查询使用 apple_music 原生工具。用户可以另行要求打开音乐窗口或目录页面。",
              ok: false)
    }

    private static var appOpenOnly: PiToolResult {
        .init(text: "用户本轮只要求打开应用窗口。请打开指定应用，并按启动回执说明结果。", ok: false)
    }

    private static var readOnlyPlayback: PiToolResult {
        .init(text: "本轮查询曲目或歌手资料。可用 media_playback(status) 或读取窗口核实曲目，随后查询资料。", ok: false)
    }

    private func appTargetMismatch(_ target: NativeAppControl.Target) -> PiToolResult {
        .init(text: "用户本轮指定的应用是「\(target.name)」。请用 desktop_app 打开 \(target.bundleID)。", ok: false)
    }

    // MARK: Shortcuts & system settings

    /// Resolve all applications before the first launch, then use Piri's normal
    /// plan/perform path for each step. A missing or renamed target stops replay.
    func phraseApps(_ names: [String]) -> [PiriShortcutPhraseStore.App]? {
        guard desktopEnabled(), (1...5).contains(names.count) else { return nil }
        var targets: [PiriShortcutPhraseStore.App] = []
        for name in names {
            guard !name.contains("/"), let plan = try? apps.plan(action: "open", name: name, exactName: true) else { return nil }
            targets.append(.init(name: plan.target.name, bundle: plan.target.bundleID))
        }
        return PiriShortcutPhraseStore.Plan.open(targets).valid ? targets : nil
    }

    func phrasePlans(_ targets: [PiriShortcutPhraseStore.App]) -> [NativeAppControl.Plan]? {
        guard desktopEnabled(), PiriShortcutPhraseStore.Plan.open(targets).valid else { return nil }
        var result: [NativeAppControl.Plan] = []
        for target in targets {
            guard let plan = try? apps.plan(action: "open", name: target.bundle, exactName: true),
                  plan.target.bundleID == target.bundle, plan.target.name == target.name else { return nil }
            result.append(plan)
        }
        return result
    }

    func hasUniqueShortcut(_ name: String) async -> Bool {
        guard !name.isEmpty, !name.hasPrefix("-") else { return false }
        let output = await Self.run("/usr/bin/shortcuts", ["list"], timeout: 15)
        return output.status == 0 && output.stdout.split(whereSeparator: \.isNewline).filter { $0 == name }.count == 1
    }

    func runConfirmedShortcut(_ name: String, valid: @escaping () -> Bool) async -> PiToolResult {
        guard valid(), await hasUniqueShortcut(name), valid(), !Task.isCancelled else {
            return .init(text: "快捷指令或确认已失效，没有运行。", ok: false)
        }
        return await runShortcut(["name": name])
    }

    private func runShortcut(_ args: [String: Any]) async -> PiToolResult {
        if args["list"] as? Bool == true {
            let output = await Self.run("/usr/bin/shortcuts", ["list"], timeout: 15)
            let names = output.stdout.split(separator: "\n").prefix(120).joined(separator: "、")
            return .init(text: names.isEmpty ? "没有找到快捷指令。" : "可用的快捷指令：\(names)", ok: output.status == 0)
        }
        guard let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return .init(text: "请提供快捷指令名称。", ok: false)
        }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "piri-shortcut-\(UUID().uuidString)")
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        var arguments = ["run", name, "--output-path", folder.appending(path: "output.txt").path]
        if let input = args["input"] as? String, !input.isEmpty {
            let inputURL = folder.appending(path: "input.txt")
            try? input.write(to: inputURL, atomically: true, encoding: .utf8)
            arguments += ["--input-path", inputURL.path]
        }
        let output = await Self.run("/usr/bin/shortcuts", arguments, timeout: 90)
        let produced = (try? String(contentsOf: folder.appending(path: "output.txt"), encoding: .utf8)) ?? ""
        guard output.status == 0 else {
            return .init(text: "快捷指令「\(name)」运行失败：\(output.stderr.prefix(300))", ok: false)
        }
        let trimmed = produced.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(text: trimmed.isEmpty ? "快捷指令「\(name)」已运行。" : "快捷指令「\(name)」输出：\(trimmed.prefix(1500))",
                     replyCard: .action(.init(title: name, detail: "已运行", symbol: "square.stack.3d.up")))
    }

    private func systemSetting(_ args: [String: Any]) async -> PiToolResult {
        let value = (args["value"] as? String)?.lowercased() ?? ""
        let script: String
        let receipt: String
        switch args["setting"] as? String {
        case "volume":
            guard let level = Double(value.filter { $0.isNumber || $0 == "." }) else {
                return .init(text: "音量需要 0 到 100 的数值。", ok: false)
            }
            let clamped = Int(min(100, max(0, level)))
            script = "set volume output volume \(clamped) without output muted"
            receipt = "音量已调到 \(clamped)%。"
        case "mute":
            script = "set volume with output muted"; receipt = "已静音。"
        case "unmute":
            script = "set volume without output muted"; receipt = "已取消静音。"
        case "dark_mode":
            let target = value == "on" || value == "true" ? "true" : value == "off" || value == "false" ? "false" : "not dark mode"
            script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(target)"
            receipt = "外观已切换。"
        default:
            return .init(text: "不支持的系统设置。", ok: false)
        }
        let output = await Self.run("/usr/bin/osascript", ["-e", script], timeout: 15)
        return output.status == 0
            ? .init(text: receipt, replyCard: .action(.init(title: "系统设置", detail: receipt, symbol: "switch.2")))
            : .init(text: output.stderr.contains("-1743")
                    ? "未更改设置：macOS 尚未授权 Plaude 控制 System Events。请在系统设置 → 隐私与安全性 → 自动化中确认权限。"
                    : "未能更改系统设置：\(output.stderr.prefix(240))", ok: false)
    }

    private struct ProcessOutput: Sendable { let status: Int32; let stdout: String; let stderr: String }

    private nonisolated static func run(_ path: String, _ arguments: [String], timeout: Double) async -> ProcessOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                do { try process.run() } catch {
                    continuation.resume(returning: .init(status: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }
                let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
                let stdout = out.fileHandleForReading.readDataToEndOfFile()
                let stderr = err.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                deadline.cancel()
                continuation.resume(returning: .init(status: process.terminationStatus,
                                                     stdout: String(decoding: stdout, as: UTF8.self),
                                                     stderr: String(decoding: stderr, as: UTF8.self)))
            }
        }
    }
}

private extension NativeAppControl.WindowOperation {
    var toolAction: String {
        switch self {
        case .maximize: "maximize"
        case .resize: "resize"
        case .move: "move"
        case .minimize: "minimize"
        case .restore: "restore"
        }
    }
}
