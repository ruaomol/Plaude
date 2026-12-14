import AppKit
import SwiftUI
import ImageIO
import ScreenCaptureKit
import PiKit
@testable import PiriAssistant

@main enum AssistantChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let quickMenu = MenuBarController.makeContextMenu()
        precondition(quickMenu.items.map(\.title) == ["打开 Duet", "Cuet 设置", "退出 Plaude"])
        precondition(quickMenu.items.map(\.keyEquivalent) == ["", ",", "q"])
        precondition(quickMenu.items.map { $0.action.map(NSStringFromSelector) ?? "" } ==
                     ["showWorkspaceWindow", "showPreferences", "quitApp"])
        print("PASS Cuet quick menu keeps only workspace, settings, and quit")
        try PiriDuplexTurnPolicy.testPolicy()
        try await PiriController.testVoiceInterruption()
        try await PiriController.testDuetCompletion(directory: FileManager.default.temporaryDirectory)
        try PiriSelectionCardLayout.validateFixtures()
        // Only pass synthetic values to the recognizer callbacks. Cancel the
        // startup task in this main-actor turn, before permission or input.
        let draft = PiriController(settings: .shared)
        draft.switchToTyping()
        draft.updateTypedDraft("原稿 ")
        draft.toggleDraftVoice()
        draft.receiveDraftVoice("天气", final: false)
        draft.receiveDraftVoice("天晴", final: false, confirmedPrefix: "天")
        precondition(draft.typed == "原稿 天晴" && draft.draftVoiceConfirmedPrefix == "原稿 天")
        draft.receiveDraftVoice("", final: false)
        precondition(draft.typed == "原稿 ")
        draft.receiveDraftVoice("天晴", final: true)
        draft.receiveDraftVoice("出门", final: false)
        precondition(draft.typed == "原稿 天晴出门" && draft.isDraftListening)
        draft.updateTypedDraft("已编辑")
        draft.receiveDraftVoice("迟到的结果", final: true)
        precondition(!draft.isDraftListening && draft.typed == "已编辑")
        draft.dismiss()

        // Mirrors the existing right-circle Ask callback; does not access a real screen or model.
        let painted = NSImage(size: .init(width: 225, height: 135), flipped: false) { frame in
            NSColor.systemOrange.setFill()
            frame.fill()
            return true
        }
        let png = NSBitmapImageRep(data: painted.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        var scope = CuetOrigin(channel: "work", profile: "alpha")
        draft.channelOrigin = { _ in scope }
        let crop = CGRect(x: 20, y: 30, width: 225, height: 135)
        draft.handoffGestureSelectionToComposer(.screenRegion(png), region: crop)
        let firstReference = draft.regionReference!
        let pixels = NSBitmapImageRep(data: firstReference.thumbnail)!
        precondition(max(pixels.pixelsWide, pixels.pixelsHigh) == 120 && firstReference.region == crop)
        draft.updateTypedDraft("未发送的草稿")
        draft.handoffGestureSelectionToComposer(.screenRegion(png), region: crop.offsetBy(dx: 18, dy: 0))
        let latestReference = draft.regionReference!
        precondition(firstReference.id != latestReference.id && draft.typed == "未发送的草稿")
        draft.detachRegion(firstReference.id)
        precondition(draft.regionReference?.id == latestReference.id)
        draft.detachRegion(latestReference.id)
        precondition(draft.regionReference == nil && draft.gestureAttachment == nil)
        draft.handoffGestureSelectionToComposer(.screenRegion(png), region: crop)
        scope = CuetOrigin(channel: "work", profile: "beta")
        draft.refreshRegionReferenceScope()
        precondition(draft.regionReference == nil && draft.gestureAttachment == nil && draft.typed == "未发送的草稿")
        draft.dismiss()

        var cancelledTranslations = 0
        let firstTranslation = draft.beginTranslation(title: "划词翻译", cancel: { cancelledTranslations += 1 })!
        draft.receiveTranslation(firstTranslation, text: "first", running: true, error: nil)
        precondition(draft.phase == .responding && draft.response == "first" && draft.floatingReply == nil)
        let latestTranslation = draft.beginTranslation(title: "截图翻译", cancel: { cancelledTranslations += 1 })!
        draft.receiveTranslation(firstTranslation, text: "late", running: false, error: nil)
        precondition(cancelledTranslations == 1 && draft.response.isEmpty)
        draft.receiveTranslation(latestTranslation, text: "只显示译文", running: false, error: nil)
        precondition(draft.phase == .idle && draft.response == "只显示译文" && draft.floatingReply == nil)
        draft.dismiss()
        precondition(cancelledTranslations == 2 && draft.typed == "未发送的草稿")
        print("PASS ephemeral Cuet translation, cancellation, no transcript archive and no draft loss")

        let systemTrack = PiriSystemNowPlaying.parse("I Think of You、Tata Young – I Believe", playing: true)
        precondition(systemTrack == .init(title: "I Think of You", artist: "Tata Young", playing: true))
        precondition(PiriSystemNowPlaying.parse("君のままで、azusa – 君のままで", playing: false)?.artist == "azusa")
        precondition(PiriSystemNowPlaying.parse("−02:13", playing: true) == nil)
        precondition(PiriSystemNowPlaying.reply(nil, language: nil).ok == false)
        let playerTools = DesktopToolbox()
        var reads = 0
        playerTools.systemNowPlaying = { valid in
            precondition(valid())
            reads += 1
            return systemTrack
        }
        for request in ["背景里放的这段音乐是谁唱的", "Give me the artist of the track I hear", "うしろで流れてる曲の情報がほしい"] {
            let result = await playerTools.handle("media_playback", ["action":"status","target":"current"],
                                                  owner:UUID(), request:request, musicPlayer:.apple, valid:{true})
            precondition(result.ok && result.text.contains("Tata Young"))
        }
        precondition(reads == 3)
        print("PASS semantic status tool uses system Now Playing independently of wording, locale and a previous player")
        checkSystemNowPlayingTransport()
        await checkCuetLocalReminders()
        var mediaBatch = PiriToolCatalog.DesktopBatch()
        mediaBatch.record(.init(text: "verified pause", evidence: .verified))
        precondition(mediaBatch.withheld(name: "media_playback", arguments: ["action":"next"])?.evidence == .withheld)
        precondition(mediaBatch.withheld(name: "media_playback", arguments: ["action":"status"]) == nil)
        print("PASS native transport buttons and seek readback validation without live playback mutations")
        try await checkNativeFiles()
        let musicLaunch = "Please open the Apple Music in my Mac."
        precondition(NativeAppControl.openRequestName(musicLaunch) == "Apple Music")
        precondition(PiriMusicRouting.explicitlyOpensMusicWindow(musicLaunch))
        precondition(DesktopToolbox().requestedOpenPlan(musicLaunch)?.target.bundleID.lowercased() == "com.apple.music")
        precondition(!PiriMusicRouting.explicitlyOpensMusicWindow("Play some jazz on Apple Music."))
        precondition(NativeAppControl.openRequestName("Open Apple Music and play a song") == nil)
        precondition(NativeAppControl.openRequestName("Could you launch Notes on my MacBook Pro?") == "Notes")
        precondition(PiriDesktopRoute.requiresForeground(musicLaunch))
        for phrase in ["Open the Apple Music website in my browser.", "Use Chrome to visit example.org",
                       "Go to example.org", "Open a new tab in Safari and scroll down"] {
            precondition(PiriWebRouting.explicitBrowserRequest(phrase) && !PiriDesktopRoute.requiresForeground(phrase), phrase)
        }
        precondition(!PiriWebRouting.explicitBrowserRequest("Open Notes on my Mac, not in a browser"))
        precondition(PiriWebRouting.requestsKeepBrowserOpen(in: "Please keep the tab open"))
        print("PASS English Music app launch resolves locally, playback, browser and compound routing")

        try PiriVoiceWriteback.testWritingIntent()
        let retryInput: [String: Any] = ["kind": "type", "text": "测试稿", "replace": true, "label": "Input"]
        var recovery = PiriToolCatalog.DesktopBatch()
        recovery.record(.init(text: "确认没发出", ok: false))
        precondition(recovery.withheld(name: "desktop_action", arguments: retryInput) == nil)
        recovery.record(.init(text: "不能确定是否送达", ok: false, desktopInputNeedsReview: true))
        precondition(recovery.withheld(name: "desktop_action", arguments: retryInput) != nil)
        precondition(recovery.withheld(name: "desktop_observe", arguments: [:]) == nil)
        recovery.record(.init(text: "原窗口已读回", desktopFrameChange: .replaced, desktopReadbackCompleted: true))
        precondition(recovery.withheld(name: "desktop_action", arguments: retryInput) == nil)
        var batch = PiriToolCatalog.DesktopBatch()
        batch.record(.init(text: "sent", evidence: .verified))
        for args: [String: Any] in [["kind": "click", "x": 777, "y": 4], ["kind": "press", "label": "new"]] {
            precondition(batch.withheld(name: "desktop_action", arguments: args)?.evidence == .withheld)
        }
        precondition(batch.withheld(name: "desktop_observe", arguments: [:]) == nil)
        for text in ["请帮我点一下同意", "点它", "点击第三个", "Please click the green button."] {
            var turn = CuetActionEvidence()
            precondition(turn.settle(kind: "click", request: text, receipt: .changed) != nil, text)
        }
        for text in ["先点 A 再点 B", "点击两下", "点击导出并保存", "Click the file and select Export"] {
            precondition(!CuetActionEvidence.oneActivation(text), text)
        }
        let shown = PiriActivity.curated([
            .init(id: "1", name: "desktop_action", state: .failed, detail: "点击「确定」", evidence: .relocate),
            .init(id: "2", name: "desktop_action", state: .done, detail: "点击界面", evidence: .verified),
            .init(id: "3", name: "desktop_action", state: .failed, evidence: .withheld),
            .init(id: "4", name: "desktop_action", state: .done, evidence: .reused),
            .init(id: "5", name: "desktop_action", state: .failed, detail: "输入「草稿」")
        ])
        precondition(shown.map(\.id) == ["2","5"])
        for text in ["你应该操作界面滚动看看。", "他后面好像又说了别的 ，你滚动看看", "Please scroll down and check."] {
            precondition(CuetScrollIntent.parse(text) == .init(up: false, inspect: true), text)
        }
        precondition(CuetScrollIntent.parse("向上滚动") == .init(up: true, inspect: false))
        for text in ["你怎么没滚动", "不要往下滚", "滚动到最底下", "滚一下左侧列表", "向下滚动然后点击保存", "scroll down to find Bob"] {
            precondition(CuetScrollIntent.parse(text) == nil, text)
        }
        for amount in [-1000, -347, -2, 1, 99, 408, 1000] {
            let steps = OrbPointerTransport.wheelSteps(delta: Double(amount))
            precondition(steps.reduce(0, +) == Int32(amount) && steps.count <= 5 && steps.allSatisfy { ($0 > 0) == (amount > 0) })
        }
        print("PASS one activation terminates, stale batch withheld, real failure kept and wheel total preserved")
        draft.switchToTyping()
        draft.updateTypedDraft("嗯，那直接替换吧。")
        draft.submitTyped()
        precondition(draft.phase == .idle && draft.response.contains("没有可安全替换") && draft.activities.isEmpty)
        draft.dismiss()
        print("PASS the user's exact confirmation needs a grounded original draft; known non-delivery can recover; uncertain delivery waits for a readback")
        precondition(PiriDesktopRoute.isSequence("打开备忘录，搜索周报，然后点击导出按钮"))
        precondition(PiriDesktopRoute.isSequence("Open Notes and search for the draft, then click Export"))
        precondition(!PiriDesktopRoute.isSequence("点击导出按钮"))
        precondition(PiriToolCatalog.usesFreshScroll(["kind":"scroll", "direction":"down"]))
        precondition(!PiriToolCatalog.usesFreshScroll(["kind":"scroll", "x":10, "direction":"down"]))
        let secondary = CGRect(x: -1300, y: -200, width: 900, height: 400)
        precondition(secondary.contains(SharedWindowControl.defaultScrollAnchor(in: secondary)))
        var clickLedger = DesktopClickLedger()
        let clickOwner = UUID(), nextClickOwner = UUID(), appStart = Date(timeIntervalSince1970: 100)
        let buttonHit = DesktopClickLedger.Target(process: 31, started: appStart, window: 15, label: "save",
                                                  point: CGPoint(x: 140, y: 50), bounds: CGRect(x: 108, y: 36, width: 64, height: 28))
        let alternateHit = DesktopClickLedger.Target(process: 31, started: appStart, window: 15, label: nil,
                                                     point: CGPoint(x: 142, y: 52), bounds: nil)
        var ledger = CuetInputLedger()
        var feedback = CuetActionEvidence()
        let before = CuetActionEvidence.Snapshot(process: 31, window: 15, controls: ["field"], values: [1], viewport: 50)
        let written = CuetActionEvidence.Snapshot(process: 31, window: 15, controls: ["field"], values: [2], viewport: 50)
        let moved = CuetActionEvidence.Snapshot(process: 31, window: 15, controls: ["field"], values: [2], viewport: 100)
        precondition(feedback.record(before: before, after: written, dispatched: true) == .changed)
        precondition(feedback.record(before: written, after: moved, dispatched: true) == .shifted)
        precondition(feedback.record(before: written, after: moved, dispatched: false) == .uncertain)
        ledger.record(.init(action: .write(1), target: buttonHit, before: before, sent: false))
        precondition(ledger.prior(.write(1), at: alternateHit, frame: written) == false)
        precondition(ledger.prior(.write(2), at: alternateHit, frame: written) == nil)
        ledger.record(.init(action: .scroll(up: false), target: buttonHit, before: written, sent: true))
        precondition(ledger.prior(.scroll(up: false), at: alternateHit, frame: written) == true)
        precondition(ledger.prior(.scroll(up: false), at: alternateHit, frame: moved) == nil)
        precondition(ledger.prior(.scroll(up: true), at: alternateHit, frame: written) == nil)
        ledger.record(.init(action: .submit, target: buttonHit, before: moved, sent: true))
        precondition(ledger.prior(.submit, at: alternateHit, frame: moved) == true)
        _ = feedback.progress("click", .verified)
        let progress = feedback.progress("type", .written)
        precondition(progress.contains("点击") && progress.contains("勿再填写"))
        print("PASS compound goals, field and viewport readback, no repeat writes, same-frame scrolling or submission")
        let replacementButton = DesktopClickLedger.Target(process: 31, started: appStart, window: 15, label: "cancel",
                                                           point: CGPoint(x: 140, y: 50), bounds: nil)
        let newWindow = DesktopClickLedger.Target(process: 31, started: appStart, window: 16, label: "save",
                                                   point: CGPoint(x: 140, y: 50), bounds: nil)
        precondition(clickLedger.prior(buttonHit, owner: clickOwner) == nil) // no proven dispatch
        clickLedger.record(buttonHit, owner: clickOwner, dispatched: true)
        var rightClick = buttonHit
        rightClick.secondary = true
        precondition(clickLedger.prior(rightClick, owner: clickOwner) == nil)
        precondition(PiriToolCatalog.usesFreshDesktopLabel(["kind": "right_click", "label": "Preview"]))
        precondition(clickLedger.prior(alternateHit, owner: clickOwner) == true)
        precondition(clickLedger.prior(replacementButton, owner: clickOwner) == nil)
        precondition(clickLedger.prior(newWindow, owner: clickOwner) == nil)
        precondition(clickLedger.prior(buttonHit, owner: nextClickOwner) == nil)
        var relocated = buttonHit
        relocated.unique = true
        clickLedger.record(relocated, owner: clickOwner, dispatched: true)
        clickLedger.record(replacementButton, owner: clickOwner, dispatched: true)
        let farAlias = DesktopClickLedger.Target(process: 31, started: appStart, window: 15, label: "save",
            point: CGPoint(x: 400, y: 15), bounds: nil, unique: true)
        precondition(clickLedger.prior(farAlias, owner: clickOwner) == true)
        precondition(clickLedger.prior(alternateHit, owner: clickOwner) == true)
        var multi = CuetActionEvidence()
        precondition(multi.settle(kind: "click", request: "点击保存然后点击关闭", receipt: .unchanged) == nil)
        for _ in 0..<3 {
            let duplicate = multi.suppressed(request: "点击保存然后点击关闭")
            precondition(duplicate.evidence == .reused && duplicate.completedTurnReply == nil)
        }
        precondition(multi.settle(kind: "click", request: "点击保存然后点击关闭", receipt: .circling) == nil)
        precondition(multi.settle(kind: "type", request: "写入文字", receipt: .uncertain) == nil)
        var exactlyOne = CuetActionEvidence()
        precondition(exactlyOne.settle(kind: "click", request: "点击保存", receipt: .uncertain) != nil)
        clickLedger.record(buttonHit, owner: clickOwner, dispatched: false)
        precondition(clickLedger.prior(alternateHit, owner: clickOwner) == false) // possibly delivered, never repeat
        clickLedger.clear(clickOwner)
        precondition(clickLedger.prior(buttonHit, owner: clickOwner) == nil)
        print("PASS click dedup retains sent and uncertain receipts across observation aliases, but not other controls, windows or turns")
        precondition(PiriVoiceWriteback.controlLabelMatches("搜索", role: "AXButton", names: ["Search Chats (⌘K)"]))
        precondition(PiriVoiceWriteback.controlLabelMatches("搜索", role: "AXButton", names: [], identifier: "chatSearchButton"))
        precondition(!PiriVoiceWriteback.controlLabelMatches("搜索", role: "AXButton", names: ["Delete"], identifier: "chatSearchButton"))
        precondition(!PiriVoiceWriteback.controlLabelMatches("搜索", role: "AXStaticText", names: ["Search Chats"]))
        let diff = CuetRewrite.changes(from: "请预约 4 点", to: "请帮忙预约 5 点")
        precondition(diff.filter { $0.change != .added }.map(\.text).joined() == "请预约 4 点")
        precondition(diff.filter { $0.change != .removed }.map(\.text).joined() == "请帮忙预约 5 点")
        let frontTools = PiriToolCatalog.names(desktop: true, floating: true)
        precondition(frontTools.contains("cuet_watch") && !PiriToolCatalog.backgroundNames(desktop: true).contains("cuet_watch"))
        precondition(!frontTools.contains("cuet_guide") && !frontTools.contains("cuet_draw"))
        let deniedCode = SCStreamError.Code.userDeclined.rawValue
        precondition(ClaudexDesktopClient.isCaptureDenied(NSError(domain: SCStreamErrorDomain, code: deniedCode)))
        precondition(!ClaudexDesktopClient.isCaptureDenied(NSError(domain: NSCocoaErrorDomain, code: deniedCode)))
        precondition(PiriDesktopClickIntent.parse("点它") == .indicated)
        precondition(PiriDesktopClickIntent.parse("帮我点一下导出按钮") == .named("导出"))
        precondition(PiriDesktopClickIntent.parse("please click the Export button") == .named("Export"))
        precondition(PiriDesktopClickIntent.parse("帮我点击删除按钮") == nil)
        precondition(PiriDesktopClickIntent.parse("点击导出按钮，然后发送") == nil)
        precondition(PiriDesktopClickIntent.parse("帮我点一首日语歌") == nil)
        let hit = PiriDesktopClickIntent.Candidate(id: "1", label: "Export", bounds: CGRect(x: 3, y: 4, width: 48, height: 16))
        let sensitive = PiriDesktopClickIntent.Candidate(id: "2", label: "Send", bounds: hit.bounds)
        let click = PiriDesktopClickIntent.named("Export")
        precondition(click.resolve([hit], region: nil)?.id == hit.id)
        precondition(click.resolve([hit, hit], region: nil) == nil)
        precondition(click.resolve([hit], region: .zero) == nil)
        precondition(PiriDesktopClickIntent.indicated.resolve([hit], region: nil) == nil)
        precondition(PiriDesktopClickIntent.indicated.resolve([sensitive], region: hit.bounds) == nil)
        precondition(PiriDesktopClickIntent.indicated.resolve([hit], region: hit.bounds)?.id == hit.id)
        precondition(PiriScreenWatch.requestedLabel(in: "等「下载」按钮出现提醒我") == "下载")
        precondition(PiriScreenWatch.requestedLabel(in: "等「下载」按钮出现然后点击") == nil)
        var watcher = CuetWatchProbe.State(mode: .gone)
        let gone = CuetWatchProbe.Sample(matches: false, signature: 1)
        let busy = CuetWatchProbe.Sample(matches: true, signature: 2)
        precondition(watcher.read(gone) == .waiting && watcher.read(gone) == .waiting)
        precondition(watcher.read(busy) == .waiting && watcher.read(gone) == .verifying)
        precondition(watcher.read(nil) == .waiting && watcher.read(gone) == .verifying && watcher.read(gone) == .matched)
        var stable = CuetWatchProbe.State(mode: .settled)
        for _ in 0..<4 { precondition(stable.read(gone) != .matched) }
        precondition(stable.read(gone) == .matched)
        precondition(stable.read(busy) == .waiting)
        try PiriVoiceEditUndo.validateFixtures()
        try PiriShortcutPhraseStore.validateFixtures()
        precondition(PiriBackgroundTaskManager.amendment(in: "补充后台任务：只看官方资料") == "只看官方资料")
        precondition(PiriBackgroundTaskManager.amendment(in: "我想补充后台任务相关资料") == nil)
        let localTasks = PiriBackgroundTaskManager(settings: .shared)
        let watch = localTasks.beginScreenWatch("导出", channel: "work", voiceOrigin: false)!
        precondition(localTasks.beginScreenWatch("另一项", channel: "main", voiceOrigin: false) == nil)
        localTasks.updateScreenWatch(watch, verifying: true)
        precondition(localTasks.items.first?.liveActivity == "正在核对控件")
        localTasks.finishScreenWatch(watch, message: "控件已出现", verified: true)
        precondition(localTasks.nextPendingDelivery(channel: "main") == nil)
        precondition(localTasks.nextPendingDelivery()?.result == "控件已出现")
        precondition(!localTasks.items[0].isActive)
        var running = PiriBackgroundTaskItem(id: "job", channelID: "work", inputID: "attempt-2",
            title: "查找网页资料", request: "fixture", status: .running, voiceOrigin: false, startedAt: .now)
        running.liveActivity = "正在查看网页资料"
        let badge = PiriBackgroundStatusPanel.State.current(items: [running], handoffs: [], channel: "work")!
        precondition(badge.id == running.inputID && badge.activity == running.liveActivity)
        precondition(PiriBackgroundStatusPanel.State.current(items: [running], handoffs: [], channel: "other") == nil)
        running.status = .cancelled
        precondition(PiriBackgroundStatusPanel.State.current(items: [running], handoffs: [], channel: "work") == nil)
        precondition(CuetTurnTools.referencesPointer("看鼠标这里的错误") && !CuetTurnTools.referencesPointer("换个鼠标"))
        precondition(CuetModelRoute.needsReasoning("比较下周五的航班", attached: false))
        precondition(!CuetModelRoute.needsReasoning("你好", attached: false))
        let basic = PiModelOption(id: "text", provider: "fixture", name: "", providerName: "", supportsImages: false)
        precondition(CuetModelRoute.choose(primary: "vision", advanced: "fixture:text", complex: true, image: true, models: [basic]) == "vision")
        for complex in [false, true] {
            for image in [false, true] {
                precondition(CuetModelRoute.choose(pinned: "chosen:exact-model", primary: "deepseek:pro",
                    advanced: "deepseek:pro", complex: complex, image: image, models: []) == "chosen:exact-model")
            }
        }
        print("PASS pinned Cuet model survives missing catalog, complex turns, and image requirements without substitution")
        let saturday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 8))!
        let monday = CuetSchedule.first(saturday, weekdays: true)
        precondition(Calendar.current.component(.weekday, from: monday) == 2 && Calendar.current.component(.hour, from: monday) == 8)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        var evidence = CuetActionEvidence()
        let frame = CuetActionEvidence.Snapshot(process: 1, window: 2, controls: ["AXButton:Run", "00:23"])
        let later = CuetActionEvidence.Snapshot(process: 1, window: 2, controls: ["00:26", "AXButton:Run"])
        precondition(evidence.record(before: frame, after: later, dispatched: true) == .unchanged)
        precondition(evidence.record(before: frame, after: later, dispatched: true) == .unchanged)
        precondition(evidence.record(before: frame, after: later, dispatched: true) == .circling)
        precondition(evidence.record(before: frame, after: nil, dispatched: false) == .uncertain)
        print("PASS Plip evidence, direct controls, watches, model route and weekday schedule")
        try await checkReplyScroll()
        try await checkActionCursor(folder)
        for scheme: ColorScheme in [.light, .dark] {
            let board = ImageRenderer(content: VStack(alignment: .leading, spacing: 12) {
                CuetRewritePreview(runs: diff, palette: .resolve(isDark: scheme == .dark))
            }.frame(width: 332).padding(16).background(CuetPalette.resolve(isDark: scheme == .dark).page)
                .environment(\.colorScheme, scheme))
            board.scale = 2
            let png = NSBitmapImageRep(cgImage: board.cgImage!).representation(using: .png, properties: [:])!
            try png.write(to: folder.appending(path: scheme == .light ? "rewrite-light.png" : "rewrite-dark.png"))
            let preview = ImageRenderer(content: VStack(spacing: 12) {
                PiriRegionReferenceChip(thumbnail: firstReference.thumbnail, followUp: {}, detach: {})
                PiriBackgroundStatusPanel.Badge(state: badge, mark: nil)
            }.padding(16).environment(\.colorScheme, scheme))
            preview.scale = 2
            guard let image = preview.cgImage,
                  let rendered = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                fatalError("Cuet native rewrite surfaces did not render")
            }
            let url = URL(fileURLWithPath: CommandLine.arguments[1])
                .appendingPathComponent(scheme == .light ? "cuet-integration-light.png" : "cuet-integration-dark.png")
            try rendered.write(to: url)
        }
        print("PASS native reference replacement, stale detach, profile boundary, action routing and real task projection")

        var replayed = 0, lassos = 0
        let tap = PiriRightLassoEvents { if case .ended = $0 { lassos += 1 } }
        tap.configure(enabled: true, excludedFrames: [CGRect(x: 10, y: 10, width: 24, height: 24)])
        func handle(_ type: CGEventType, _ x: CGFloat, target: Int64 = 321) -> Bool {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x,y: 16), mouseButton: .right)!
            event.flags = []
            event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
            event.setIntegerValueField(.eventTargetUnixProcessID, value: target)
            return tap.handle(type, event: event) { _ in replayed += 1 }
        }
        precondition(handle(.rightMouseDown, 15) && handle(.rightMouseDown, 50, target: Int64(getpid())))
        precondition(!handle(.rightMouseDown, 50) && handle(.rightMouseUp, 50) && replayed == 1)
        precondition(!handle(.rightMouseDown, 50) && !handle(.rightMouseUp, 50, target: 322) && replayed == 1)
        precondition(!handle(.rightMouseDown, 50) && !handle(.rightMouseDragged, 100) && !handle(.rightMouseUp, 50))
        await withCheckedContinuation { resume in DispatchQueue.main.async { resume.resume() } }
        precondition(lassos == 1 && replayed == 1)
        let firstOwner = UUID(), nextOwner = UUID()
        tap.configure(enabled: true, excludedFrames: [], ownerEpoch: firstOwner)
        precondition(!handle(.rightMouseDown, 50))
        tap.configure(enabled: true, excludedFrames: [], ownerEpoch: nextOwner)
        precondition(!handle(.rightMouseDragged, 100) && handle(.rightMouseUp, 50))
        await withCheckedContinuation { resume in DispatchQueue.main.async { resume.resume() } }
        precondition(lassos == 1 && replayed == 2, "A stale press opened a lasso in the new owner")
        print("PASS draft repair, multiple utterances, late result, right-click replay and single owner-bound lasso")
        try PiriWorkspaceMotion.validateTranscriptCapsuleFixtures()
        try PiriWorkspaceMotion.validateReplyDisclosureFixtures()
        try PiriWorkspaceMotion.validateReplyRetractionFixtures()
        print("PASS overlapping speech, transcript sizing and reversible panel transitions")
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let facts = PlaudeMemory()
        let save = ["action": "save", "text": "我爱喝燕麦拿铁"]
        facts.load(directory: directory)
        precondition(!facts.handle(save, valid: { false }).ok)
        precondition(facts.handle(save, valid: { true }).ok)
        precondition(facts.handle(save, valid: { true }).ok && facts.facts.count == 1)
        let id = facts.facts[0].id.uuidString
        facts.load(directory: directory.appending(path: "other"))
        precondition(facts.facts.isEmpty && !facts.handle(["action": "forget", "id": id], valid: { true }).ok)
        facts.load(directory: directory)
        let recall = facts.handle(["action": "search", "query": "燕麦拿铁"], valid: { true })
        precondition(recall.ok && recall.text.contains(id))
        let revise = ["action": "replace", "id": id, "text": "我喜欢喝不加糖的燕麦拿铁。"]
        let result = facts.handle(revise, valid: { true })
        precondition(result.ok && !facts.handle(revise, valid: { true }).ok)
        precondition(facts.handle(["action": "forget", "id": facts.facts[0].id.uuidString], valid: { true }).ok)
        facts.load(directory: directory)
        precondition(facts.facts.isEmpty)
        let file = directory.appending(path: "memory.json")
        let broken = Data("corrupt".utf8)
        try broken.write(to: file)
        facts.load(directory: directory)
        precondition(!facts.handle(save, valid: { true }).ok)
        let unchanged = try Data(contentsOf: file)
        precondition(unchanged == broken)
        precondition(!PiriNotes.requested(in: "帮我记住我最喜欢的颜色"))
        precondition(PiriNotes.requested(in: "搜索 Apple 备忘录"))
        precondition(CallWakeWords.match("早安小熊", phrases: ["piri": "早安小熊"]) == "piri")
        let tools = PiriToolCatalog.names(desktop: true)
        precondition(Set(tools).count == tools.count && tools.contains("apple_music") && tools.contains("plaude_memory"))
        precondition(PiRuntime.resource("Pi/native-tools.mjs") != nil)
        print("PASS memory, profile separation, stale changes, corruption, Notes separation, wake phrase, \(tools.count) foreground tools")
        let sheet = NSImage(size: NSSize(width: 720, height: 585))
        sheet.lockFocus()
        NSColor(red: 0.98, green: 0.977, blue: 0.963, alpha: 1).setFill()
        NSRect(origin: .zero, size: sheet.size).fill()
        for (i, mood) in (SiriOrb.Mood.allCases + [.resting]).enumerated() {
            let x = CGFloat(180 * (i % 4)), y = CGFloat(390 - 195 * (i / 4))
            guard let frame = SiriOrb.proof(mood, phase: 2, dark: i == 11) else { fatalError("Metal render failed") }
            if i == 11 {
                NSColor(white: 0.16, alpha: 1).setFill()
                NSRect(x: x, y: y, width: 180, height: 195).fill()
            }
            frame.draw(in: NSRect(x: x+12, y: y+33, width: 156, height: 156))
            let title = NSAttributedString(string: (i == 11 ? "Dark" : mood.rawValue.capitalized),
                attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: i == 11 ? NSColor.white : NSColor.darkGray])
            title.draw(at: NSPoint(x: x+90-title.size().width/2, y: y+12))
        }
        sheet.unlockFocus()
        try NSBitmapImageRep(data: sheet.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: out.appending(path: "orb.png"))
        let renderer = ImageRenderer(content: PiriReplyCardView(card: result.replyCard!)
            .frame(width: 312).padding(18).background(Color(hex: 0xF7F6F2)).environment(\.colorScheme, .light))
        renderer.scale = 2
        guard let card = renderer.cgImage else { fatalError("Missing reply card") }
        try NSBitmapImageRep(cgImage: card).representation(using: .png, properties: [:])!.write(to: out.appending(path: "card.png"))

        // Verify Cuet handoff store persistence, light-paper default, and Claude editorial handoff card render
        precondition(!PiriBackdropStyle.cuetDefault.isDark || NSApp?.appearance?.name == .darkAqua)
        let handoffDir = directory.appending(path: "handoffs")
        let handoffStore = CuetHandoffStore()
        handoffStore.load(directory: handoffDir)
        let task = CuetDuetAction.task("整理本周产品设计评审纪要并同步到日程")
        let recorded = handoffStore.recordDuet(action: task, channelID: "work")
        let job = recorded.taskID!
        precondition(recorded.status == .handedOff && handoffStore.activeCount == 0)
        handoffStore.syncDuetJobs([job: .init(channel: "other", status: "running")])
        precondition(handoffStore.activeCount == 0 && handoffStore.records(forChannel: "main").isEmpty)
        handoffStore.syncDuetJobs([job: .init(channel: "work", status: "running")])
        _ = handoffStore.recordDuet(action: task, channelID: "work")
        precondition(handoffStore.records.count == 1 && handoffStore.activeCount == 1)
        let reloadedStore = CuetHandoffStore()
        reloadedStore.load(directory: handoffDir)
        precondition(reloadedStore.records.count == 1 && reloadedStore.records[0].id == recorded.id)
        handoffStore.syncDuetJobs([job: .init(channel: "work", status: "done")])
        precondition(handoffStore.liveRecord(for: .init(record: recorded))?.status == .completed)
        let earlyJob = UUID()
        reloadedStore.syncDuetJobs([earlyJob.uuidString: .init(channel: "work", status: "review")])
        let early = reloadedStore.recordDuet(action: .task("核对", id: earlyJob), channelID: "work")
        precondition(early.status == .review)
        let handoffCard = PiriReplyCard.handoff(.init(record: recorded))
        let handoffRenderer = ImageRenderer(
            content: PiriReplyCardView(card: handoffCard)
                .environment(\.cuetHandoffStore, handoffStore)
                .frame(width: 312)
                .padding(18)
                .background(Color(hex: 0xF7F6F2))
                .environment(\.colorScheme, .light)
        )
        handoffRenderer.scale = 2
        guard let handoffImage = handoffRenderer.cgImage else { fatalError("Missing handoff card") }
        try NSBitmapImageRep(cgImage: handoffImage).representation(using: .png, properties: [:])!.write(to: out.appending(path: "handoff-card.png"))
        // Verify PiriSpeechReveal batch arrival, blur-to-clear optical curve, and settling retention
        var reveal = PiriSpeechReveal()
        reveal.update(.init(text: "帮我查一下今天的天气预报", confirmedPrefix: "帮我查一下", animates: true), at: 10.0)
        precondition(reveal.marks.count == 7 && reveal.marks.first?.offset == 5, "Existing draft must stay still")
        precondition(reveal.marks[0].rise(at: 10) == 3 && reveal.marks[0].softness(at: 10.12) < 0.2)
        reveal.update(.init(text: "帮我查一下今天的天气预报", confirmedPrefix: "帮我查一下今天的天气预报", animates: false), at: 10.12)
        precondition(reveal.hasActiveMarks(at: 10.12) && reveal.marks.count == 7, "Expected in-flight marks to survive settling")
        reveal.update(.init(text: "今天 👨‍👩‍👧 出门", confirmedPrefix: "", animates: true), at: 11)
        let last = reveal.marks.last!.startsAt
        reveal.update(.init(text: "明后天 👨‍👩‍👧 出门", confirmedPrefix: "", animates: true), at: 11.03)
        precondition(reveal.marks.last?.startsAt == last && reveal.marks.last?.offset == 7)
        reveal.update(.init(text: "", confirmedPrefix: "", animates: true), at: 11.04)
        precondition(reveal.marks.isEmpty)
        reveal.update(.init(text: "Hello, again!", confirmedPrefix: "", animates: true, role: .reply), at: 12)
        precondition(reveal.marks[0].startsAt == 12 && reveal.marks[4].startsAt == 12 && reveal.marks[6].startsAt == 12.04)
        precondition(!reveal.hasActiveMarks(at: 12.37))

        let actionCard = PiriReplyCard.action(.init(
            title: "已打开系统设置",
            detail: "已切换到显示与外观偏好设置。",
            symbol: "gearshape",
            destination: URL(fileURLWithPath: "/System/Applications/System Settings.app")
        ))
        let actionHost = NSHostingView(
            rootView: PiriReplyCardView(card: actionCard)
                .frame(width: 312)
                .padding(18)
                .background(Color(hex: 0xF7F6F2))
                .environment(\.colorScheme, .light)
        )
        actionHost.appearance = NSAppearance(named: .aqua)
        actionHost.frame = NSRect(origin: .zero, size: actionHost.fittingSize)
        actionHost.layoutSubtreeIfNeeded()
        if let rep = actionHost.bitmapImageRepForCachingDisplay(in: actionHost.bounds) {
            actionHost.cacheDisplay(in: actionHost.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "action-card.png"))
        }
        // Render full floating conversation card (user pill + action card + quiet footer) via NSHostingView
        let convController = PiriController(settings: .shared)
        let activity = PiriActivity(id: "m1", name: "plaude_memory", state: .done, detail: "不加糖燕麦拿铁")
        let convPayload = PiriWorkspacePayload.reply(.init(
            turn: 1,
            question: "记住我喜欢喝不加糖的燕麦拿铁",
            answer: "好的，我已经记住了。",
            activity: activity,
            activities: [activity],
            showsMusicControls: false,
            cards: [result.replyCard!]
        ))
        let convHost = NSHostingView(
            rootView: PiriConversationView(
                controller: convController,
                payload: convPayload,
                width: 320,
                heightLimit: 460,
                openSettings: {},
                openInWorkspace: {}
            )
            .frame(width: 320)
            .background(Color(hex: 0xF7F6F2), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color(hex: 0x141413).opacity(0.085), lineWidth: 0.75))
            .padding(18)
            .background(Color(hex: 0xEAE8E1))
            .environment(\.colorScheme, .light)
        )
        convHost.appearance = NSAppearance(named: .aqua)
        convHost.frame = NSRect(origin: .zero, size: convHost.fittingSize)
        convHost.layoutSubtreeIfNeeded()
        if let rep = convHost.bitmapImageRepForCachingDisplay(in: convHost.bounds) {
            convHost.cacheDisplay(in: convHost.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "conversation.png"))
        }
        for dark in [false, true] {
            let steps = [PiriActivity(id: "a", name: "desktop_observe", state: .done),
                         PiriActivity(id: "b", name: "desktop_app", state: .done)]
            let reply = PiriWorkspacePayload.reply(.init(turn: 2, question: "帮我找到显示设置",
                answer: "已经打开了，可以在这里调整分辨率和亮度。", activity: steps.last,
                activities: steps, showsMusicControls: false, cards: [actionCard]))
            let palette = CuetPalette.resolve(isDark: dark)
            let host = NSHostingView(rootView: PiriConversationView(
                controller: convController, payload: reply, width: 328, heightLimit: 408,
                openSettings: {}, openInWorkspace: {})
                .frame(width: 328).background(palette.page, in: RoundedRectangle(cornerRadius: 22))
                .padding(16).background(dark ? Color.black : Color(hex: 0xEAE8E1))
                .environment(\.colorScheme, dark ? .dark : .light))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            precondition(host.bounds.height <= 442 && host.bounds.height > 200)
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: dark ? "steps-dark.png" : "steps.png"))
            }
        }
        // Verify all redesigned Claude-acoustic earcons synthesize cleanly
        for cue in PiriEarcon.allCases {
            precondition(!cue.title.isEmpty)
        }
        for cue in [PiriEarcon.waiting, .operationWait, .orbHover, .toolStep, .messageAppear, .settingTick] {
            precondition(!cue.isAudible, "Frequent interaction unexpectedly scheduled audio")
        }
        let music = PiriEarcon.offlineEarcons()
        var waveIDs = Set<Data>()
        for (name, wave) in music {
            let peak = wave.map(abs).max() ?? 0
            let active = wave.reduce(0.0) { $0 + Double($1 * $1) }
            let edge = zip(wave.dropFirst(2), wave).reduce(0.0) {
                let d = Double($1.0 - $1.1)
                return $0 + d * d
            }
            precondition(wave.allSatisfy(\.isFinite) && peak > 0.003 && peak <= 0.155
                && wave.suffix(2).allSatisfy { abs($0) < 0.000001 }
                && edge / max(active, 1e-12) < 0.20
                && waveIDs.insert(wave.withUnsafeBytes { Data($0) }).inserted,
                "Invalid Cuet audio: \(name)")
        }
        print("PASS \(waveIDs.count) Cuet earcons with distinct warm PCM, quiet tails, and bounded transients")
        print("PASS Metal renders, PiriSpeechReveal settling, SwiftUI reply/conversation/handoff cards, persistence, and earcon catalog")
        precondition(!PiriNotes.requested(in: "记住饮食偏好，不能再用备忘录了"))
        let payload = PiriToolCatalog.all.filter { tools.contains($0.name) }.map {
            ["name": $0.name, "label": $0.label, "description": $0.description, "parameters": $0.parameters] as [String: Any]
        }
        try JSONSerialization.data(withJSONObject: payload).write(to: out.appending(path: "tools.json"))
        try checkWorkspace(result.replyCard!, directory: directory.appending(path: "chat"), out: out)
        try audioPreview(out)
    }

    @MainActor static func checkActionCursor(_ folder: URL) async throws {
        let art = try await DuetMarkArt.shared.value
        let screen = CGRect(x: -1200, y: -240, width: 1200, height: 800)
        for x in [screen.minX + 2, screen.midX, screen.maxX - 3] {
            for y in [screen.minY + 3, screen.midY, screen.maxY - 2] {
                let point = CGPoint(x: x, y: y)
                let placement = CuetActionCursor.Placement(point: point, screen: screen)
                precondition(placement.origin.x + placement.tip.x == point.x && placement.origin.y + 52 - placement.tip.y == point.y)
                precondition(screen.contains(CGPoint(x: x + (placement.right ? 32 : -32), y: y + (placement.down ? -30 : 30))))
            }
        }
        let actions: [CuetCursorArt.Action] = [.click, .rightClick, .write, .scroll(up: false), .scroll(up: true), .drag]
        func contour(_ path: CGPath) -> [(CGPathElementType, [CGPoint])] {
            var elements: [(CGPathElementType, [CGPoint])] = []
            path.applyWithBlock { pointer in
                let e = pointer.pointee
                let n: Int
                switch e.type {
                case .moveToPoint, .addLineToPoint: n = 1
                case .addQuadCurveToPoint: n = 2
                case .addCurveToPoint: n = 3
                case .closeSubpath: n = 0
                @unknown default: n = 0
                }
                elements.append((e.type, Array(UnsafeBufferPointer(start: e.points, count: n))))
            }
            return elements
        }
        let neutral = contour(CuetCursorArt.inkOutline(for: .click, age: 0, reduced: false, down: true))
        let topology = neutral.map { $0.0 }
        let rest = neutral.flatMap { $0.1 }
        precondition(topology.filter { $0 == .moveToPoint }.count == 1 && topology.last == .closeSubpath)
        var poses: [[CGPoint]] = []
        let clay = CuetCursorArt.bodyOutline(art: art, action: .click, age: 0, reduced: false, down: true)
        var clayPoses: [CGRect] = []
        for action in actions {
            let shape = CuetCursorArt.bodyOutline(art: art, action: action, age: 0.13, reduced: false, down: true)
            let still = CuetCursorArt.bodyOutline(art: art, action: action, age: 0.13, reduced: true, down: true)
            precondition(still == clay && shape != clay && !clayPoses.contains(shape.boundingBoxOfPath))
            clayPoses.append(shape.boundingBoxOfPath)
        }
        for action in actions {
            for frame in 0...32 {
                let time = Double(frame) / 60
                let path = CuetCursorArt.inkOutline(for: action, age: time, reduced: false, down: true)
                let segments = contour(path)
                let box = path.boundingBoxOfPath
                precondition(segments.map { $0.0 } == topology && segments.first?.1 == [.zero])
                let width = (box.width + CuetCursorArt.outlineWidth) * CuetCursorArt.scale
                let height = (box.height + CuetCursorArt.outlineWidth) * CuetCursorArt.scale
                precondition(width <= 23 && height <= 21, "Oversized cursor: \(action) \(frame), \(width) × \(height)")
                if frame == 8 {
                    let pose = segments.flatMap { $0.1 }
                    precondition(pose != rest && !poses.contains(pose))
                    poses.append(pose)
                    let still = contour(CuetCursorArt.inkOutline(for: action, age: time, reduced: true, down: true))
                    precondition(still.flatMap { $0.1 } == rest)
                }
                if frame == 32 { precondition(segments.flatMap { $0.1 } == rest) }
            }
        }
        let preview = CGImageDestinationCreateWithURL(folder.appending(path: "cuet-cursor.gif") as CFURL,
                                                       "com.compuserve.gif" as CFString, actions.count * 12, nil)!
        CGImageDestinationSetProperties(preview, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<(actions.count * 12) {
            let ctx = CGContext(data: nil, width: 480, height: 208, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: 208)
            ctx.scaleBy(x: 1, y: -1)
            for side in 0...1 {
                ctx.setFillColor(NSColor(side == 0 ? CuetPalette.resolve(isDark: false).page :
                                        CuetPalette.resolve(isDark: true).page).cgColor)
                ctx.fill(CGRect(x: 240 * side, y: 0, width: 240, height: 208))
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(side * 240 + 48), y: 43)
                ctx.scaleBy(x: 6, y: 6)
                CuetCursorArt.draw(in: ctx, art: art, action: actions[i / 12],
                                   age: Double(i % 12) * 0.043, reduced: false, right: true, down: true)
                ctx.restoreGState()
            }
            let frame = ctx.makeImage()!
            if i % 12 == 3 {
                try NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])!
                    .write(to: folder.appending(path: "cuet-action-\(i / 12).png"))
            }
            if i == 0 {
                try NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])!
                    .write(to: folder.appending(path: "cuet-cursor.png"))
            }
            CGImageDestinationAddImage(preview, frame, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.05]] as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(preview))
        print("PASS native Cuet cursor: one continuous ink contour, six morphs, fixed hotspot and reduced motion")
    }

    @MainActor static func checkReplyScroll() async throws {
        func body(_ turn: Int, _ rows: Int) -> some View {
            CuetReplyScroll(turn: turn) {
                Text((0..<rows).map { "第\($0)段" }.joined(separator: "\n"))
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
            }.frame(width: 310, height: 140)
        }
        let host = NSHostingView(rootView: body(1, 24))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 310, height: 140),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        func layout() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
        }
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        try await layout()
        guard let scroll = find(host) else { fatalError("Missing native reply viewport") }
        let clip = scroll.contentView
        func gap() -> CGFloat { clip.isFlipped ? clip.documentRect.maxY - clip.bounds.maxY : clip.bounds.minY - clip.documentRect.minY }
        precondition(clip.documentRect.height > 160 && abs(gap()) < 2, "initial bottom \(gap()) \(clip.documentRect)")
        host.rootView = body(1, 45)
        try await layout()
        precondition(abs(gap()) < 2, "stream did not follow")
        clip.scroll(to: CGPoint(x: 0, y: clip.bounds.minY + (clip.isFlipped ? -120 : 120)))
        scroll.reflectScrolledClipView(clip)
        try await layout()
        let offset = clip.bounds.minY
        precondition(gap() > 100, "scrolled reader pulled back")
        host.rootView = body(1, 60)
        try await layout()
        precondition(abs(clip.bounds.minY - offset) < 2 && gap() > 100, "lost reader position")
        host.rootView = body(2, 60)
        try await layout()
        precondition(abs(gap()) < 2, "new turn did not follow")
        print("PASS native reply initial bottom, growth, paused reading and new turn")
    }

    @MainActor static func checkWorkspace(_ card: PiriReplyCard, directory: URL, out: URL) throws {
        let host = PiriController(settings: .shared)
        let chat = PiriChatController(controller: host, settings: .shared, storageDirectory: directory)
        let id = UUID()
        let reply = PiriFloatingReply(id: id, question: "请记住我喝拿铁不加糖。",
            answer: "记住了，下次点燕麦拿铁时不加糖。", cards: [card], activities: [],
            attachment: nil, showsMusicControls: false, isComplete: true)
        precondition(chat.openFloatingReply(reply) && chat.openFloatingReply(reply))
        precondition(chat.activeThreadID == id && chat.activeMessages.count == 2 && chat.threads.count == 1)
        chat.draft = "下次再继续"
        precondition(PiriPrompt.system.contains("Cuet") && PiriBackgroundPrompt.system.contains("Cuet"))
        let owner = UUID().uuidString
        let assistant = PlaudeAssistant(profile: owner, window: nil, openMain: {})
        let target = CuetOrigin(channel: "work", turns: 1)
        precondition(assistant.record(reply, origin: target))
        precondition(assistant.record(reply, origin: target))
        let native = [TranscriptItem(kind: .user, text: "mock1"), TranscriptItem(kind: .assistant, text: "mock2"),
                      TranscriptItem(kind: .user, text: "mock3")]
        let records = assistant.conversationRecords(channel: "work", native: native)
        precondition(records.count == 1 && records[0]["anchorBeforeItemID"] as? String == native[2].id)
        precondition(assistant.conversationRecords(channel: "other", native: native).isEmpty)
        var evidence = CallSpeechEvidence()
        evidence.observe(voiced: true, seconds: 0.16)
        precondition(!evidence.canFinalize)
        evidence.recognize("好")
        precondition(evidence.canFinalize && !evidence.takeStart())
        let joined = assistant.contextHistory(native, channel: "work")
        precondition(joined.map(\.text) == ["mock1", "mock2", reply.question, reply.answer, "mock3"])
        precondition(assistant.contextHistory(native, channel: "other") == native && assistant.hasCards("work"))
        let extra = PiriFloatingReply(id: UUID(), question: "另一通电话", answer: "保留",
            cards: [], activities: [], attachment: nil, showsMusicControls: false, isComplete: true)
        precondition(assistant.record(extra, origin: CuetOrigin(channel: "work", turns: 2)))
        let key = records[0]["id"] as! String
        precondition(assistant.deletion(channel: "work", record: key, owner: "other") == nil)
        let plan = assistant.deletion(channel: "work", record: key, owner: owner)!
        try assistant.delete(plan)
        do { try assistant.delete(plan); fatalError("Applied stale delete") } catch {}
        let reopened = PlaudeAssistant(profile: owner, window: nil, openMain: {})
        precondition(reopened.conversationRecords(channel: "work", native: native).count == 1)
        precondition(reopened.contextHistory(native, channel: "work").map(\.text) == native.map(\.text) + [extra.question, extra.answer])
        try assistant.clearChannel("work")
        precondition(!assistant.hasMessages("work") && !assistant.hasCards("work"))
        chat.finishWorkspace()
        let restored = PiriChatController(controller: host, settings: .shared, storageDirectory: directory)
        restored.selectThread(id)
        precondition(restored.activeMessages.last?.cards == [card] && restored.draft == "下次再继续")
        print("PASS floating reply, Duet ordering and isolation, saved draft, memory card history")
    }

    @MainActor static func audioPreview(_ out: URL) throws {
        let meter = PiriLevels()
        let synthetic = (0..<640).map { i -> Float in i < 320 ? 0.135 * sin(Float(i) * 0.23) : 0 }
        let measured = PiriSpeaker.envelope(of: synthetic, sampleRate: 16000)
        precondition(measured.count == 2 && measured[0] > 0.5 && measured[1] == 0)
        meter.feedOutput(measured[0], at: 1)
        meter.feedInput(0.12, at: 1)
        precondition(meter.sample(at: 1.02).output > 0.25 && meter.sample(at: 1.02).input > 0.25)
        precondition(meter.sample(at: 1.5).output < 0.001 && meter.sample(at: 1.5).input < 0.001)
        meter.reset()
        let animated = CGImageDestinationCreateWithURL(out.appending(path: "voice.gif") as CFURL, "com.compuserve.gif" as CFString, 96, nil)!
        CGImageDestinationSetProperties(animated, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var mic = OrbVoiceStroke(), voice = OrbVoiceStroke()
        let titles = ["听取", "思考", "播报"]
        for i in 0..<96 {
            autoreleasepool {
                let t = Float(i)*0.04
                let intensity = max(0, sin(t*5.8)*0.5+0.5) * (i < 85 && i > 4 ? 1 : 0)
                let instant = Double(t)
                meter.feedInput(intensity*0.17, at: instant)
                meter.feedOutput(Double(intensity), at: instant)
                let sample = meter.sample(at: instant)
                mic.advance(input: sample.input, output: 0, dt: 0.04)
                voice.advance(input: 0, output: sample.output, dt: 0.04)
                let sheet = NSImage(size: NSSize(width: 528, height: 200))
                sheet.lockFocus()
                NSColor(red: 0.98, green: 0.977, blue: 0.965, alpha: 1).setFill()
                NSRect(origin: .zero, size: sheet.size).fill()
                let frames = [
                    SiriOrb.proof(.listening, phase: t*1.55, dark: false, amplitude: sample.input, stroke: mic),
                    SiriOrb.proof(.thinking, phase: t*1.25, dark: false, amplitude: 0),
                    SiriOrb.proof(.speaking, phase: t*1.45, dark: false, amplitude: sample.output, stroke: voice)
                ]
                for (j, frame) in frames.enumerated() {
                    let center = CGFloat(88+176*j)
                    frame!.draw(in: NSRect(x: center-78, y: 37, width: 156, height: 156))
                    let label = NSAttributedString(string: titles[j],
                        attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.darkGray])
                    label.draw(at: NSPoint(x: center - label.size().width/2, y: 14))
                }
                sheet.unlockFocus()
                CGImageDestinationAddImage(animated, sheet.cgImage(forProposedRect: nil, context: nil, hints: nil)!,
                    [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.04]] as CFDictionary)
            }
        }
        precondition(CGImageDestinationFinalize(animated))
        print("PASS 20 ms PCM meter, audio decay, animated ink samples")
    }
}
