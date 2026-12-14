import AppKit
import Foundation
import OSLog

/// Answers native tool calls from either backend and owns per-turn window and playback evidence.
@MainActor
final class DesktopToolbox {
    private static let logger = Logger(subsystem: "local.piri.assistant", category: "desktop-tools")
    struct TrackSelection {
        let intent: PiriMusicRouting.SingleTrack
        let before: DesktopMusicEvidence.Playback?
        let originalArtist: String?
        let title: String?
        let artist: String?

        func confirmedTrack(in playback: DesktopMusicEvidence.Playback) -> DesktopMusicEvidence.Track? {
            guard let track = playback.playingTrack else { return nil }
            let titleMatches = title.map { track.matches(title: $0) } ?? false
            let artistMatches = artist.map { Self.key(track.artist) == Self.key($0) } ?? false
            switch intent {
            case .named(let query):
                if artist != nil, !artistMatches { return nil }
                let name = Self.key(query)
                let matched = track.matches(title: query) ||
                    [track.artist + track.title, track.artist + "的" + track.title, track.title + track.artist]
                    .contains { Self.key($0) == name }
                return matched ? track : nil
            case .selected(let change, let sameArtist):
                if sameArtist {
                    guard let originalArtist, Self.key(track.artist) == Self.key(originalArtist) else { return nil }
                }
                if let previous = before?.track {
                    if !track.sameRecording(as: previous), titleMatches || artistMatches { return track }
                    return !change && titleMatches && artistMatches ? track : nil
                }
                return !change && titleMatches && artistMatches ? track : nil
            }
        }

        static func key(_ value: String) -> String {
            let simplified = value.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? value
            return simplified.precomposedStringWithCompatibilityMapping.lowercased().filter { $0.isLetter || $0.isNumber }
        }
    }

    private struct TrackReadback {
        let app: NSRunningApplication
        let windowID: Int
        let selection: TrackSelection
    }

    let desktop = SharedWindowControl()
    private let apps = NativeAppControl()
    private let feedback = DesktopWindowFeedback()
    private let egoBrowser = PiriEgoBrowser()
    private var desktopSelectionOwner: UUID?
    private var verifiedPopularOwner: UUID?
    private var failedMusicSelections: Set<UUID> = []
    private var trackReadbacks: [UUID: TrackReadback] = [:]
    private var inputReviewOwners: Set<UUID> = []
    private var originalTrackArtists: [UUID: String] = [:]
    /// Piri never shares the screen; `SharedWindowControl` only needs an idle instance.
    private let share = ScreenShare()

    var browserContext: String? { egoBrowser.context }

    /// Lets brief desktop operations finish the window-light sweep before fading out.
    func endTurn(_ owner: UUID, cancelled: Bool) {
        inputReviewOwners.remove(owner)
        egoBrowser.endTurn(owner)
        failedMusicSelections.remove(owner)
        trackReadbacks[owner] = nil
        originalTrackArtists[owner] = nil
        if cancelled { feedback.clear(owner: owner) }
        else { feedback.finish(owner: owner) }
        if desktopSelectionOwner == owner { desktopSelectionOwner = nil }
        if verifiedPopularOwner == owner { verifiedPopularOwner = nil }
        desktop.clearTurn(owner: owner)
    }

    func reset() async {
        inputReviewOwners.removeAll()
        await egoBrowser.reset()
        failedMusicSelections.removeAll()
        trackReadbacks.removeAll()
        originalTrackArtists.removeAll()
        desktopSelectionOwner = nil
        verifiedPopularOwner = nil
        feedback.clear(immediate: true)
        desktop.clear()
    }

    func handle(_ name: String, _ args: [String: Any], owner: UUID, request: String,
                foreground: NSRunningApplication? = nil, musicPlayer: PiriMusicRouting.Player? = nil,
                previousWindow: PiriDesktopWindow? = nil,
                answerLanguage: String? = nil,
                valid: @escaping () -> Bool) async -> PiToolResult {
        let previous = desktop.observationID(for: owner)
        var result = await handleTool(name, args, owner: owner, request: request, foreground: foreground,
                                      musicPlayer: musicPlayer, previousWindow: previousWindow,
                                      answerLanguage: answerLanguage, valid: valid)
        let current = desktop.observationID(for: owner)
        if current != previous { result.desktopFrameChange = current == nil ? .invalidated : .replaced }
        if result.ok, result.musicDestinationChange == nil, current != nil, current != previous,
           let musicPlayer, musicPlayer != .apple,
           PiriMusicRouting.player(forBundleID: desktop.selectedBundleID) == musicPlayer {
            result.musicDestinationChange = .opened(musicPlayer)
        }
        if PiriToolCatalog.foregroundInteractionTools.contains(name) {
            Self.logger.info("tool=\(name, privacy: .public) evidence=\(result.desktopFrameChange.rawValue, privacy: .public) ok=\(result.ok) window=\(result.desktopWindow?.windowID ?? 0) details=\(result.text.prefix(200), privacy: .private)")
        }
        return result
    }

    private func handleTool(_ name: String, _ args: [String: Any], owner: UUID, request: String,
                            foreground: NSRunningApplication?, musicPlayer: PiriMusicRouting.Player?,
                            previousWindow: PiriDesktopWindow?, answerLanguage: String?,
                            preparingInput: Bool = false,
                            valid: @escaping () -> Bool) async -> PiToolResult {
        guard valid() else { return .init(text: "请求已过期。", ok: false) }
        let images = args["include_images"] as? Bool ?? true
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
        do {
            if let readback = trackReadbacks[owner] {
                if name == "desktop_observe" {
                    return try await verifyTrackSelection(readback, owner: owner, request: request, images: images,
                                                          finishIfUnverified: true, valid: valid)
                }
                if name == "desktop_action"
                    || name == "desktop_app" && !["list_windows", "list_running"].contains(args["action"] as? String ?? "")
                    || name == "media_playback" && args["action"] as? String != "status" {
                    return .init(text: "选曲输入已发出。请先用 desktop_observe 回读这次选曲的结果。", ok: false)
                }
            }
            switch name {
            case "desktop_observe":
                let explicitWindowID = args["window_id"] as? Int
                var windowID = explicitWindowID
                let appName = (args["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let suppliedApp = appName.flatMap { $0.isEmpty ? nil : $0 }
                let scope = (args["scope"] as? String).flatMap(PiriDesktopScope.init(rawValue:))
                    ?? (suppliedApp == nil && windowID == nil ? PiriDesktopScope.requested(in: request) : nil)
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
                } else if suppliedApp == nil, let desktopMusicPlayer {
                    targetApp = try? observationApplication(named: nil, owner: owner, foreground: foreground,
                                                           provider: desktopMusicPlayer)
                    if targetApp == nil || targetApp?.isHidden == true {
                        let plan = try apps.plan(action: "open", name: desktopMusicPlayer.title)
                        return try await performApp(plan, owner: owner, observe: true, images: images,
                                                    request: request, valid: valid)
                    }
                } else {
                    targetApp = try observationApplication(named: suppliedApp, owner: owner, foreground: foreground,
                                                           provider: selectedProvider)
                }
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
                    readMusicEvidence: wantsMusicEvidence(request),
                    readText: args["read_text"] as? Bool == true, requiredWindowID: windowID, valid: valid)
                return result(observation, owner: owner)

            case "desktop_app":
                guard let action = args["action"] as? String else {
                    return .init(text: "缺少应用操作类型。", ok: false)
                }
                let app = (args["app"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if action == "list_windows" {
                    let bundleID = app.isEmpty ? nil : try apps.resolveURL(named: app).bundleID
                    let windows = try await desktop.listWindows(app: bundleID, valid: valid)
                    return .init(text: Self.describeWindows(windows))
                }
                if ["maximize", "resize", "move", "minimize", "restore"].contains(action) {
                    let operation: NativeAppControl.WindowOperation
                    switch action {
                    case "maximize": operation = .maximize
                    case "minimize": operation = .minimize
                    case "restore": operation = .restore
                    case "resize":
                        guard let width = args["width"] as? Int, let height = args["height"] as? Int,
                              width > 0, height > 0 else {
                            return .init(text: "调整窗口尺寸需要正整数 width 和 height。", ok: false)
                        }
                        operation = .resize(width: width, height: height)
                    default:
                        guard let x = args["x"] as? Int, let y = args["y"] as? Int else {
                            return .init(text: "移动窗口需要左上角的桌面坐标 x、y。", ok: false)
                        }
                        operation = .move(x: x, y: y)
                    }
                    let target = app.isEmpty ? foreground?.bundleIdentifier ?? "" : app
                    let plan = try apps.plan(action: "activate", name: target, windowOperation: operation,
                                              windowID: args["window_id"] as? Int)
                    return try await performApp(plan, owner: owner, observe: args["observe"] as? Bool == true,
                                                images: images, request: request, windowID: args["window_id"] as? Int,
                                                valid: valid)
                }
                if action != "list_running", app.isEmpty {
                    return .init(text: "缺少应用名称或 Bundle ID。", ok: false)
                }
                let plan = try apps.plan(action: action, name: app, destination: args["destination"] as? String)
                if action == "quit" || action == "hide" { feedback.clear(owner: owner) }
                return try await performApp(plan, owner: owner,
                                            observe: args["observe"] as? Bool == true
                                                || desktopMusicPlayer != nil && (action == "open" || action == "activate"),
                                            images: images, request: request, valid: valid)

            case "desktop_action":
                if inputReviewOwners.contains(owner) {
                    return .init(text: "上一项输入的送达状态未确认。请用 desktop_observe 核对原窗状态，再决定下一步。",
                                 ok: false, desktopInputNeedsReview: true)
                }
                let canBindLabel = PiriToolCatalog.usesFreshDesktopLabel(args) || PiriToolCatalog.usesFreshScroll(args)
                let hasTargetOptions = ["app", "window_id", "scope"].contains { args[$0] != nil }
                if hasTargetOptions && !canBindLabel {
                    return .init(text: "app、window_id 或 scope 可以和唯一的 label 一起定位控件。坐标、按键或控件编号请先用 desktop_observe 取得本轮回执。", ok: false)
                }
                if canBindLabel, hasTargetOptions || desktop.observationID(for: owner) == nil {
                    let targetOptions = args.filter { ["app", "window_id", "scope"].contains($0.key) }
                        .merging(["include_images": images]) { first, _ in first }
                    let observed = await handleTool("desktop_observe", targetOptions, owner: owner,
                        request: request, foreground: foreground, musicPlayer: musicPlayer,
                        previousWindow: previousWindow, answerLanguage: answerLanguage,
                        preparingInput: true, valid: valid)
                    guard observed.ok, desktop.observationID(for: owner) != nil else { return observed }
                }
                var input = args
                let doubleClick = args["kind"] as? String == "double_click"
                if doubleClick { input["kind"] = "click" }
                let kind = input["kind"] as? String ?? ""
                let effectiveTrackIntent: PiriMusicRouting.SingleTrack? = trackIntent
                    ?? (selectedProvider == .netEase && PiriMusicRouting.correctsCurrentTrack(request)
                        ? .selected(change: true, sameArtist: false) : nil)
                var trackReadback: TrackReadback?
                if let effectiveTrackIntent, selectedProvider == .netEase,
                   let app = desktop.selectedApplication,
                   let windowID = desktop.observedWindowID(for: owner),
                   ["click", "press", "key"].contains(kind), doubleClick || args["track_title"] != nil {
                    let title = Self.trackField(args["track_title"])
                    let artist = Self.trackField(args["track_artist"])
                    let frameID = desktop.observationID(for: owner)?.uuidString
                    var before = desktop.musicEvidence(observation: frameID, owner: owner)?.playback
                    if before?.track == nil || before?.transport == .unknown {
                        before = await PiriDesktopMedia.netEasePlayback(in: app, windowID: windowID, valid: valid) ?? before
                    }
                    if originalTrackArtists[owner] == nil { originalTrackArtists[owner] = before?.track?.artist }
                    let originalArtist = originalTrackArtists[owner]
                    if case .selected(_, let sameArtist) = effectiveTrackIntent {
                        if sameArtist, let artist, let originalArtist,
                           TrackSelection.key(artist) != TrackSelection.key(originalArtist) {
                            return .init(text: "原曲歌手是「\(originalArtist)」。请选择同一歌手的另一首。", ok: false)
                        }
                    }
                    trackReadback = TrackReadback(app: app, windowID: windowID,
                        selection: .init(intent: effectiveTrackIntent, before: before, originalArtist: originalArtist,
                                         title: title, artist: artist))
                }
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
                            return result(refreshed, owner: owner, prefix: retryFailure.localizedDescription + "\n", ok: false)
                        }
                    }
                } catch let failure as SharedWindowControl.Failure where failure.requiresFreshObservation && desktopSelectionOwner == owner {
                    return await observeAfter(failure.localizedDescription + " 本次输入未发送。", owner: owner,
                                              images: images, request: request, mode: .automatic,
                                              readText: args["read_text"] as? Bool == true, ok: false, valid: valid)
                }
                if receipt.reusedActivation {
                    return .init(text: receipt.text, ok: receipt.fullyDispatched,
                                 desktopInputNeedsReview: !receipt.fullyDispatched)
                }
                if let point = receipt.pointerLocation {
                    feedback.pulseAction(atQuartzPoint: point, strength: 1.0)
                } else {
                    feedback.pulseAction(strength: 0.85)
                }
                if !receipt.fullyDispatched { inputReviewOwners.insert(owner) }
                if let trackReadback {
                    trackReadbacks[owner] = trackReadback
                    var result = try await verifyTrackSelection(trackReadback, owner: owner, request: request, images: images,
                                                                inputReceipt: receipt.text, valid: valid)
                    result.desktopInputNeedsReview = !receipt.fullyDispatched
                    return result
                }
                if kind == "scroll" {
                    try await Task.sleep(for: .milliseconds(100))
                    guard valid() else { return .init(text: "已结束本轮操作。", ok: false) }
                    let readText = args["read_text"] as? Bool == true || !images
                    let scrollMode: SharedWindowControl.ObservationMode = receipt.observationMode == .vision && !readText ? .vision : .automatic
                    var result = await observeAfter(receipt.text, owner: owner, images: images, request: request,
                                                    mode: scrollMode, readText: readText,
                                                    requiredWindowID: receipt.windowID,
                                                    ok: receipt.fullyDispatched, valid: valid)
                    result.desktopInputNeedsReview = !receipt.fullyDispatched
                    return result
                }
                if receipt.fullyDispatched, args["observe_after"] as? Bool == false { return .init(text: receipt.text) }
                if kind == "type", args["submit"] as? Bool == true {
                    try await Task.sleep(for: .milliseconds(180))
                } else if receipt.pointerLocation != nil, ["click", "press", "type"].contains(kind) {
                    try await Task.sleep(for: .milliseconds(115))
                }
                let mode: SharedWindowControl.ObservationMode = receipt.pointerLocation == nil
                    && receipt.observationMode == .vision ? .automatic : receipt.observationMode
                var observed = await observeAfter(receipt.text, owner: owner, images: images, request: request,
                                                  mode: mode, readText: args["read_text"] as? Bool == true,
                                                  requiredWindowID: receipt.fullyDispatched ? nil : receipt.windowID,
                                                  ok: receipt.fullyDispatched, valid: valid)
                observed.desktopInputNeedsReview = !receipt.fullyDispatched
                return observed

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
                    valid: valid
                )
                if egoAction != "close", browserResult.ok, let egoApp = runningEgoBrowser() {
                    feedback.showApplication(egoApp, owner: owner, waitForWindow: true, valid: valid)
                    if ["site_search", "search", "search_jd", "open", "navigate", "click", "follow", "fill", "press", "scroll", "select_tab"].contains(egoAction ?? "") {
                        feedback.pulseAction(strength: 0.82)
                    }
                }
                return browserResult

            case "media_playback":
                guard let operation = PiriMediaOperation(args),
                      var target = PiriCurrentMedia.Target(rawValue: args["target"] as? String ?? "current") else {
                    return .init(text: "请提供有效的播放操作和秒数。", ok: false)
                }
                if target == .current, let provider = selectedProvider {
                    let designated: PiriCurrentMedia.Target? = switch provider {
                    case .apple: .appleMusic
                    case .netEase: .netease
                    default: nil
                    }
                    guard let designated else {
                        return .init(text: "当前无法验证「\(provider.title)」的播放状态。", ok: false)
                    }
                    guard target == .current || target == designated else { return playerMismatch(provider) }
                    target = designated
                }
                if selectedProvider == .netEase, trackIntent != nil, operation != .status {
                    return .init(text: "本轮是选一首曲目。请用 desktop_observe 和 desktop_action 在网易云音乐选择目标曲目。", ok: false)
                }
                let frontTarget = foreground.flatMap(PiriCurrentMedia.Target.identify)
                if target == .appleMusic || (target == .current && frontTarget == .appleMusic) { return .init(text:"此宿主不接入 Apple Music 账号。",ok:false) }
                let knownWindow = operation == .status && target == .netease
                    && PiriMusicRouting.player(forBundleID: previousWindow?.bundleID) == .netEase ? previousWindow : nil
                let knownApp = knownWindow?.application
                let targetForeground = knownApp ?? foreground
                if operation != .status,
                   let mediaApp = try? PiriCurrentMedia.application(for: target, foreground: targetForeground) {
                    feedback.showApplication(mediaApp, owner: owner)
                }
                let receipt = try await PiriCurrentMedia.perform(operation, target: target, foreground: targetForeground,
                    windowID: knownApp == nil ? nil : knownWindow?.windowID, valid: valid)
                guard valid(), !Task.isCancelled else { throw CancellationError() }
                if operation != .status { feedback.pulseAction(strength: 0.85) }
                let status = PiriCurrentMedia.summary(receipt, operation: operation, language: answerLanguage)
                let next = if operation == .status, trackIntent != nil, let provider = selectedProvider, provider != .apple {
                    "\n这项只读取播放状态。继续选曲请读取「\(provider.title)」窗口并操作搜索框或选曲列表。"
                } else { "" }
                return .init(text: status + next,
                             ok: operation != .status || receipt.isPaused != nil || receipt.title != nil,
                             desktopWindow: receipt.desktopPlayback?.window, desktopPlayback: receipt.desktopPlayback)

            case "local_files":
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
        inputReviewOwners.remove(owner)
        outline(observation, owner: owner)
        let window = NSRunningApplication(processIdentifier: observation.processIdentifier)
            .flatMap { PiriDesktopWindow(app: $0, windowID: observation.windowID) }
        let playback = window.flatMap { window in
            observation.mediaEvidence?.playback?.track.map { PiriDesktopPlayback(window: window, track: $0) }
        }
        return .init(text: prefix + "【当前窗口画面】\n" + observation.text, image: observation.image, ok: ok,
                     desktopWindow: window, desktopPlayback: playback)
    }

    private func wantsMusicEvidence(_ request: String) -> Bool {
        PiriMusicRouting.player(forBundleID: desktop.selectedBundleID) == .netEase
            && (PiriMusicRouting.mentionsDailyRecommendations(request) || PiriMusicRouting.singleTrack(in: request) != nil
                || PiriMusicRouting.songQuery(in: request) != nil || PiriMusicRouting.refersToPlayback(request)
                || PiriMusicRouting.correctsCurrentTrack(request))
    }

    private static func trackField(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, text.count <= 160 else { return nil }
        return text
    }

    private func verifyTrackSelection(_ readback: TrackReadback, owner: UUID, request: String, images: Bool,
                                      inputReceipt: String? = nil, finishIfUnverified: Bool = false,
                                      valid: @escaping () -> Bool) async throws -> PiToolResult {
        var lastPlayback: DesktopMusicEvidence.Playback?
        for delay in [150, 280, 460] {
            try await Task.sleep(for: .milliseconds(delay))
            guard valid(), trackReadbacks[owner] != nil else { throw CancellationError() }
            lastPlayback = await PiriDesktopMedia.netEasePlayback(in: readback.app, windowID: readback.windowID,
                                                                 valid: valid)
            guard valid(), !Task.isCancelled else { throw CancellationError() }
            if let lastPlayback, let track = readback.selection.confirmedTrack(in: lastPlayback) {
                trackReadbacks[owner] = nil
                let reply: String
                switch PiriReplyLanguage.detect(in: request) {
                case "en": reply = "Now playing “\(track.title)” by \(track.artist)."
                case "ja": reply = "\(track.artist)の「\(track.title)」を再生しています。"
                default: reply = "正在播放\(track.artist)的《\(track.title)》。"
                }
                return completedSelection(reply, track: track, readback: readback)
            }
        }
        if let lastPlayback, let track = lastPlayback.track, lastPlayback.transport != .unknown {
            trackReadbacks[owner] = nil
            let state = lastPlayback.transport == .playing ? "正在播放" : "已暂停"
            if lastPlayback.transport == .playing, case .selected = readback.selection.intent,
               let previous = readback.selection.before?.track, !track.sameRecording(as: previous) {
                let reply: String
                switch PiriReplyLanguage.detect(in: request) {
                case "en": reply = "The player switched to “\(track.title)” by \(track.artist). I couldn’t verify it was the track selected."
                case "ja": reply = "再生は\(track.artist)の「\(track.title)」に切り替わりました。選んだ曲かどうかは確認できませんでした。"
                default: reply = "播放器已切到\(track.artist)的《\(track.title)》，暂未能核实它与刚才选中的是同一首。"
                }
                return completedSelection(reply, track: track, readback: readback)
            }
            return await observeAfter("底栏回读到《\(track.title)》／\(track.artist)，\(state)。尚未确认所选曲目已播放。",
                                      owner: owner, images: images, request: request, requiredWindowID: readback.windowID,
                                      ok: false, valid: valid)
        }
        let text = inputReceipt.map { $0 + "\n" } ?? ""
        if finishIfUnverified {
            trackReadbacks[owner] = nil
            let reply: String
            switch PiriReplyLanguage.detect(in: request) {
            case "en": reply = "I sent the track selection, but couldn’t verify which song is playing."
            case "ja": reply = "曲を選ぶ操作は済みましたが、再生中の曲は確認できませんでした。"
            default: reply = "已执行选曲操作，暂时无法核实当前播放的是哪一首。"
            }
            return .init(text: text + reply, completedTurnReply: reply)
        }
        return .init(text: text + "本次选曲已经发出，暂时未读到底栏状态。请先用 desktop_observe 回读同一窗口。", ok: false)
    }

    private func completedSelection(_ reply: String, track: DesktopMusicEvidence.Track,
                                    readback: TrackReadback) -> PiToolResult {
        let window = PiriDesktopWindow(app: readback.app, windowID: readback.windowID)
        return .init(text: reply, musicDestinationChange: .opened(.netEase), completedTurnReply: reply,
                     desktopWindow: window, desktopPlayback: window.map { .init(window: $0, track: track) })
    }

    private func observeAfter(_ receipt: String, owner: UUID, images: Bool, request: String, waitForWindow: Bool = false,
                              mode: SharedWindowControl.ObservationMode? = nil, readText: Bool = false,
                              requiredWindowID: Int? = nil, ok: Bool = true,
                              valid: @escaping () -> Bool) async -> PiToolResult {
        do {
            let observation = try await desktop.observe(share, owner: owner, mode: mode, includeImages: images,
                                                        waitForWindow: waitForWindow,
                                                        readMusicEvidence: wantsMusicEvidence(request),
                                                        readText: readText,
                                                        requiredWindowID: requiredWindowID,
                                                        valid: valid)
            return result(observation, owner: owner, prefix: receipt + "\n", ok: ok)
        } catch {
            return .init(text: receipt + "\n后续观察未完成。\(error.localizedDescription) 请重新观察并核对当前状态。", ok: ok)
        }
    }

    private func playerMismatch(_ selected: PiriMusicRouting.Player) -> PiToolResult {
        let guidance = selected == .netEase ? "请用 desktop_observe 查看网易云音乐窗口，并按当前窗口回执操作。"
            : "请使用该服务对应的播放工具。"
        return .init(text: "用户本轮指定「\(selected.title)」。\(guidance)", ok: false)
    }
}
