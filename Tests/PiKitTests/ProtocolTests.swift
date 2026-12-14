import Foundation
import CoreGraphics
import PiKit
import CryptoKit

@main struct ProtocolChecks {
    static func main() async throws {
        let suite = ProtocolChecks()
        try await suite.testCodexSharedSendDoesNotHydrateHistory()
        try await suite.testCodexAppServerLifecycle()
        try await suite.testCodexNativeApprovalChoices()
        try await suite.testCodexApprovalReviewerTransport()
        try suite.testIntelligentUIProtocol()
        suite.testDockLandingKeepsContactAndSettles()
        suite.testSessionWorkspaceOrderAndRemoval()
        try suite.testProjectCreationPreservesExistingFiles()
        suite.testPopoverAvoidsViewportClipping()
        suite.testTypedToolResultsSurviveACPReplayIDs()
        suite.testContextUsageSnapshot()
        try suite.testCompressionAcknowledgements()
        try suite.testGitChangesAndLiteralPaths()
        suite.testCodeUsageAndDateRanges()
        try suite.testIsolatedWorktreePreservesDirtySource()
        try suite.testEveryUTF8PartitionAndMultipleFrames()
        suite.testInvalidProtocolOutputFailsExplicitly()
        try suite.testBlankCRLFDoesNotBreakFrameParsing()
        suite.testInterleavedToolsPreserveInputAndStatus()
        try suite.testAntigravityTranscriptUpdates()
        try await suite.testAntigravityPermissionTransport()
        suite.testStableMessageIDsAndTurnBoundaries()
        suite.testReplayedUsersRemainSeparateAndUsageIsAuthoritative()
        suite.testOriginalCLITerminalCursorAndUTF8()
        suite.testTurnProjectionAndOrphanPermissionUpdates()
        suite.testIndependentRuntimeRejectsInheritedCredentialsAndSharedCLI()
        try suite.testMissingWorkspaceFallsBackBeforeSessionCreate()
        suite.testModelResolutionRPCFailure()
        suite.testPiProviderFailureIsActionableAndPrivate()
        try suite.testDeliverablesRequireRealFilesAndRespectWorkspaceBoundary()
        suite.testReusedWireIDsDoNotRewriteEarlierNodes()
        suite.testChronologicalSegmentsNeverMoveRenderedProse()
        suite.testThoughtDurationsUseLiveBoundariesOnly()
        suite.testWorkingMarkSeamsAndRemountContinuity()
        try suite.testConfirmedApprovalModesAndPlanningCommands()
        suite.testEffortTrackingDetentsAndRelease()
        suite.testSuggestionPanelReservesComposerSpace()
        suite.testCodeCompanionRoutesStayOnWorkbench()
        try suite.testTaskActivityUsesObservedToolsAndExistingFiles()
        try suite.testWorkspaceBrowserMatchesAndBoundaries()
        suite.testComponentInteractionsRestoreOriginalGeometry()
        try suite.testDesktopClawdUpstreamAssetsAndStateProjection()
        suite.testClawdSpeechAndStreamingBoundaries()
        suite.testCallDispositionNeverReachesCaptionOrSpeech()
        suite.testClawdBodyAnchoredSurfaceGeometry()
        suite.testLocalDaydreamPolicy()
        suite.testComposerPrimaryModes()
        suite.testTerminalOutputPresentation()
        try await suite.testSkillCatalogLoadingAndInvalidation()
        suite.testOpaquePermissionChoices()
        suite.testRealQuestionSchemaAndTranscriptPlacement()
        suite.testConfirmedQuestionBatchRejectsStaleOrPartialForms()
        suite.testPolishedQuestionHistoryRestoresActualAnswers()
        suite.expectEqual(try QuestionToolsets.enabled(.null), ["pi-acp", "clarify"])
        suite.expectEqual(try QuestionToolsets.enabled(.array([.string("custom"), .string("clarify")])), ["custom", "clarify"])
        print("PASS: protocol checks: composer call/send/stop modes, complete idle rotation, Clawd speech clock and streaming boundaries, desktop Clawd state and upstream assets, observed thought timing, compression acknowledgements, popup collision and expansion, context classification, per-file Git changes, polished question history, confirmed question batches, structured questions, real component choreography, cached lazy skill catalogue, downward suggestion viewport, workbench companion routes, real task activity, effort detents, protocol, approvals, planning, stable timeline, animation seams and runtime isolation.")
    }
    func testDockLandingKeepsContactAndSettles() {
        for distance in [0.0, 80, 700, 2400] {
            let motion = ClawdDockLanding(distance:distance,velocity:1200,direction:-distance)
            let start = motion.frame(at:0), airborne = motion.frame(at:motion.flight/2)
            expectEqual(start.travel,0); expectEqual(start.height,0)
            precondition(airborne.height > 0 && airborne.travel > 0 && airborne.travel < 1)
            let contact = motion.frame(at:motion.flight)
            expectEqual(contact.travel,1); expectEqual(contact.height,0)
            let crouch = motion.frame(at:motion.flight+0.1)
            precondition(crouch.scaleY < 0.8 && crouch.scaleX > 1.1 && crouch.dust != nil)
            for step in 0...66 {
                let frame = motion.frame(at:motion.flight+Double(step)/100)
                expectEqual(frame.travel,1); expectEqual(frame.height,0)
                precondition(frame.scaleX > 0 && frame.scaleY > 0, "Recovery inverted the sprite")
            }
            let end = motion.frame(at:motion.duration+1)
            precondition(end.finished && end.dust == nil)
            expectEqual(end.scaleX,1);expectEqual(end.scaleY,1)
        }
    }
    func testLocalDaydreamPolicy() {
        expectEqual(ClawdDaydream.idleChoices, ClawdDaydream.allCases)
        precondition(!ClawdDaydream.allCases.contains { $0.asset == "clawd-heart-eyes.svg" }, "Heart eyes must not be selectable as an idle animation")
        precondition(ClawdDaydream.allowed(visible:true,phase:.idle,busy:false,interacting:false,typing:false))
        for phase in [DesktopClawdPhase.thinking,.working,.juggling,.attention,.notification,.error] {
            precondition(!ClawdDaydream.allowed(visible:true,phase:phase,busy:false,interacting:false,typing:false))
        }
        for args in [(false,false,false,false),(true,true,false,false),(true,false,true,false),(true,false,false,true)] {
            precondition(!ClawdDaydream.allowed(visible:args.0,phase:.idle,busy:args.1,interacting:args.2,typing:args.3))
        }
        let root=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Clawd")
        for dream in ClawdDaydream.allCases { precondition(FileManager.default.fileExists(atPath:root.appendingPathComponent(dream.asset).path)) }
        precondition(ClawdIdleRoutine.assets.isDisjoint(with:ClawdIdleRoutine.excludedAssets))
        for routine in ClawdIdleRoutine.allCases {
            for pose in routine.poses {
                precondition(pose.duration>0 && FileManager.default.fileExists(atPath:root.appendingPathComponent(pose.asset).path))
            }
        }
        var rotation=ClawdIdleRotation(),previous:ClawdIdleRoutine?
        for _ in 0..<20 {
            var round=Set<ClawdIdleRoutine>()
            for _ in ClawdIdleRoutine.allCases {
                let next=rotation.next();precondition(next != previous,"Idle pose immediately repeated")
                round.insert(next);previous=next
            }
            expectEqual(round,Set(ClawdIdleRoutine.allCases))
        }
    }
    func testCallDispositionNeverReachesCaptionOrSpeech() {
        let speech = "晚安，早点睡。"
        for trailer in ["\n<call-state n=\"7\">farewell</call-state>",
                        "<call-state n=\"7\">{\"state\":\"farewell\",\"mood\":\"happy\"}</call-state>",
                        "\n<call-state n=\"7\">{\"state\":\"listen\",\"mood\":\"annoyed\",\"memory\":[{\"kind\":\"thread\",\"quote\":\"明天面试\"}]}</call-state>"] {
            for end in trailer.indices {
                let partial = speech + String(trailer[...end])
                let item = TranscriptItem(kind: .assistant, text: partial)
                expectEqual(CompanionReplyProjection.text([item], streaming: true), speech)
                expectEqual(CompanionReplyProjection.text([item], streaming: true,includingExpressions:true), speech)
            }
        }
        let inline="<call-state n=\"7\">{\"state\":\"farewell\"}</call-state>"
        for offset in 0...inline.count {
            let item=TranscriptItem(kind:.assistant,text:speech+"[EMO happy]"+String(inline.prefix(offset)))
            expectEqual(CompanionReplyProjection.text([item],streaming:true),speech)
            expectEqual(CompanionReplyProjection.text([item],streaming:true,includingExpressions:true),speech+"[EMO happy]")
        }
        let ordinary = "换行\n也能正常显示。2 < 3，<Example>只是文字。"
        expectEqual(CompanionReplyProjection.text([TranscriptItem(kind: .assistant, text: ordinary)]), ordinary)
        let quiet="<call-state n=\"2\">{\"state\":\"continue\"}</call-state>"
        for prefix in ["","[EMO curious]"] {
            for offset in 0...quiet.count {
                var transcript=Transcript();transcript.user(CompanionDialogue.screenObservation)
                transcript.items.append(.init(kind:.assistant,text:prefix+String(quiet.prefix(offset))))
                expectEqual(CompanionReplyProjection.text(transcript.items,streaming:true),"")
            }
        }
        print("PASS: model call-state is hidden at every streaming boundary, including silent first-line observations, before caption and speech")
    }
    func testComposerPrimaryModes() {
        expectEqual(ComposerPrimaryMode.resolve(running:false,text:""),.call)
        expectEqual(ComposerPrimaryMode.resolve(running:false,text:" \n\t"),.call)
        expectEqual(ComposerPrimaryMode.resolve(running:false,text:"你好 👩🏽‍💻"),.send)
        expectEqual(ComposerPrimaryMode.resolve(running:false,text:"",hasAttachments:true),.send)
        expectEqual(ComposerPrimaryMode.resolve(running:false,text:"",dictating:true),.send)
        expectEqual(ComposerPrimaryMode.resolve(running:false,text:"",answering:true),.send)
        for text in ["","继续"] { expectEqual(ComposerPrimaryMode.resolve(running:true,text:text),.stop) }
    }
    func testTerminalOutputPresentation() {
        expectEqual(TerminalOutputPresentation.plainText("terminal result\n\n- **output:** total 0\ndrwx------@ 9 example staff 288 Oct 21 17:52 .\nlong-file-name"), "output: total 0\ndrwx------@ 9 example staff 288 Oct 21 17:52 .\nlong-file-name")
        expectEqual(TerminalOutputPresentation.plainText("```sh\npwd\n```"), "pwd")
        expectEqual(TerminalOutputPresentation.plainText("Request\n{\"command\":\"pwd\"}\nResponse\n/Users/test"), "/Users/test")
        expectEqual(TerminalOutputPresentation.plainText("plain\n  spacing\n"), "plain\n  spacing")
    }
    func testClawdBodyAnchoredSurfaceGeometry() {
        let screens = [CGRect(x: 0,y: 0,width: 1440,height: 900), CGRect(x: -1920,y: 80,width: 1920,height: 1080)]
        for screen in screens {
            for scale in [0.7, 1.0, 1.6] {
                let metrics = ClawdSurfaceMetrics(bodyWidth: 40*scale)
                for point in [CGPoint(x: screen.midX,y: screen.midY), CGPoint(x: screen.minX+12,y: screen.minY+16), CGPoint(x: screen.maxX-12,y: screen.maxY-16)] {
                    let torso = CGRect(x: point.x-22.666667*scale,y: point.y-16*scale,width: 40*scale,height: 32*scale)
                    let placed = ClawdSurfacePlacement.attached(to: torso,size: CGSize(width: metrics.width,height: metrics.maxHeight),in: screen)
                    precondition(screen.contains(placed.frame), "Bubble escaped a display")
                    precondition(placed.tip.x >= torso.minX-12 && placed.tip.x <= torso.maxX+12, "Tail lost its torso at an edge")
                    let edge = placed.tailOnTop ? torso.minY : torso.maxY
                    precondition(abs(placed.tip.y-edge) <= 8, "Tail became detached from its body")
                    precondition(placed.frame.width <= torso.width*4.7, "The compact composer grew independently of its pet")
                }
            }
        }
        let ordinary = ClawdSurfaceMetrics(), large = ClawdSurfaceMetrics(bodyWidth: 40*1.6)
        precondition(abs(large.width-ordinary.width*1.6) < 1)
        precondition(ClawdSurfaceMetrics(bodyWidth: .nan).width.isFinite)
    }
    func testClawdSpeechAndStreamingBoundaries() {
        var writer = ClawdTypewriter("蟹👨‍👩‍👧‍👦好。")
        var ends: [Int] = []
        for _ in 0..<100 { let r = writer.advance(1/30); if !r.isEmpty { ends.append(r.upperBound) } }
        expectEqual(writer.visible, "蟹👨‍👩‍👧‍👦好。")
        precondition(!ends.contains(2), "Typewriter split a composed emoji")
        for _ in 0..<600 { _ = writer.advance(1/60) }
        writer.append("连续输出")
        _ = writer.advance(1/60)
        precondition(writer.visible == "蟹👨‍👩‍👧‍👦好。","Network wait accumulated reveal debt")
        for _ in 0..<30 { _ = writer.advance(1/60) }
        expectEqual(writer.visible,"蟹👨‍👩‍👧‍👦好。连续输出")
        var clock = ClawdVoiceClock(); clock.reset(10)
        let first = clock.place(now: 10, weak: false, final: false, rate: 13, length: 0.085)!
        clock.mark("，")
        let next = clock.place(now: 10.01, weak: false, final: false, rate: 13, length: 0.085)!
        precondition(abs(next-first-0.085-0.14) < 0.00001)
        for _ in 0..<50 { _ = clock.place(now: 10, weak: false, final: false, rate: 13, length: 0.085) }
        precondition(clock.place(now: 10, weak: true, final: false, rate: 13, length: 0.085) == nil)
        precondition(clock.place(now: 10, weak: true, final: true, rate: 13, length: 0.085) != nil)
        var overlap=ClawdVoiceClock();overlap.reset(0)
        let a=overlap.place(now:0,weak:false,final:false,rate:20,length:0.2)!
        let b=overlap.place(now:0,weak:false,final:false,rate:20,length:0.2)!
        precondition(abs(b-a-0.05)<0.00001,"Speech clock serialized overlapping units instead of following Coopanion")
        overlap.mark("，")
        let c=overlap.place(now:0,weak:false,final:false,rate:20,length:0.2)!
        precondition(abs(c-0.39)<0.00001,"Punctuation lost its independent voice silence")
        var stream = ClawdReplyStream(); stream.prime(id: "history", text: "旧回复")
        expectEqual(stream.consume(id: "history", text: "旧回复", running: false), [])
        expectEqual(stream.consume(id: "new", text: "你好，准备好了。", running: true), ["你好，准备好了。"])
        expectEqual(stream.consume(id: "new", text: "你好，准备好了。", running: false), [])
        expectEqual(stream.consume(id: "new", text: "你好，准备好了。", running: false), [])
        _ = stream.consume(id: "code", text: "说明\n```swift\nprint(1)\n", running: true)
        let parts = stream.consume(id: "code", text: "说明\n```swift\nprint(1)\n```\n完成了。", running: false)
        precondition(!parts.joined().contains("print") && parts.joined().contains("完成了"))
        expectEqual(stream.consume(id: "code", text: "修改后的正文", running: false), [])
    }
    func testDesktopClawdUpstreamAssetsAndStateProjection() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Clawd")
        let theme = try DesktopClawdTheme(data: Data(contentsOf: root.appendingPathComponent("theme.json")))
        let pin = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: root.appendingPathComponent("UPSTREAM.json")))
        expectEqual(pin["revision"].string, "823afd436cd5374879e3e412fa06dac23ca61067")
        guard case .object(let assets) = pin["assets"] else { preconditionFailure("Missing upstream inventory") }
        expectEqual(assets.count, 50)
        for (name, hash) in assets {
            let data = try Data(contentsOf: root.appendingPathComponent(name))
            expectEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), hash.string)
        }
        let current = DesktopClawdActivity(sessionID: "current-chat", phase: .thinking)
        let background = DesktopClawdActivity(sessionID: "background-code", phase: .juggling, subagents: 2)
        expectEqual(DesktopClawdActivity.dominant([current, background]).sessionID, "background-code")
        let permission = DesktopClawdActivity(sessionID: "permission", phase: .notification)
        expectEqual(DesktopClawdActivity.dominant([.init(sessionID: "error", phase: .error), permission]).sessionID, "permission")
        expectEqual(DesktopClawdActivity.dominant([]).phase, .idle)
        for enabled in [false, true] { for detached in [false, true] { for available in [false, true] { for ready in [false,true] {
            let expected: DesktopClawdPresentation = !enabled || !ready ? .hidden : detached ? .desktop : available ? .docked : .hidden
            expectEqual(DesktopClawdPresentation.resolve(enabled: enabled, detached: detached, codeSurfaceAvailable: available, appReady: ready), expected)
        } } } }
        expectEqual(theme.asset(phase: .working, working: 1, subagents: 0), "clawd-working-typing.svg")
        expectEqual(theme.asset(phase: .working, working: 2, subagents: 0), "clawd-headphones-groove.svg")
        expectEqual(theme.asset(phase: .working, working: 3, subagents: 0), "clawd-working-building.svg")
        expectEqual(theme.asset(phase: .juggling, working: 1, subagents: 1), "clawd-headphones-groove.svg")
        expectEqual(theme.asset(phase: .juggling, working: 1, subagents: 2), "clawd-working-juggling.svg")
        for phase in DesktopClawdPhase.allCases {
            for mini in [false, true] {
                let name = theme.asset(phase: phase, working: 1, subagents: 0, mini: mini)
                precondition(assets[name] != nil, "State \(phase) references missing asset \(name)")
            }
        }
        for (seconds, phase) in [(0.0, DesktopClawdPhase.idle), (59.9, .idle), (60, .yawning), (63, .dozing), (599, .dozing), (600, .collapsing), (601, .sleeping)] {
            expectEqual(theme.restingPhase(idleFor: seconds), phase)
        }
        expectEqual(theme.seconds("minDisplay", "working", fallback: 99), 1)
        expectEqual(theme.seconds("minDisplay", "attention", fallback: 99), 4)
        let screens = [CGRect(x: -1920, y: -80, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 1512, height: 900)]
        for origin in [CGPoint(x: -2300, y: -500), CGPoint(x: -1000, y: 500), CGPoint(x: 1600, y: 1200)] {
            let fitted = DesktopClawdGeometry.fitted(CGRect(origin: origin, size: CGSize(width: 216, height: 216)), to: screens)
            precondition(screens.contains { $0.contains(fitted) })
        }
        let orphan = CGRect(x: -1900, y: -400, width: 216, height: 216)
        precondition(screens[1].contains(DesktopClawdGeometry.fitted(orphan, to: [screens[1]])))
        // Motion runs the pinned Coopanion kit; its real simulation and native
        // projection are checked by coopanion.test.mjs / CoopanionInteraction.
        print("PASS: 50 unmodified upstream assets; background/permission priority; session/subagent tiers; sleep sequence; multi-display geometry")
    }
    func testOpaquePermissionChoices() {
        let once = PermissionChoice(.object(["optionId": .string("opaque-81"), "kind": .string("allow_once"), "name": .string("Proceed")]))
        expectEqual(once.id, "opaque-81"); expectEqual(once.label, "允许一次"); expectEqual(once.allowsOnce, true)
        let reject = PermissionChoice(.object(["optionId": .string("opaque-82"), "kind": .string("reject_once"), "name": .string("No")]))
        expectEqual(reject.rejects, true); expectEqual(reject.label, "拒绝")
        let session = PermissionChoice(.object(["optionId": .string("opaque-83"), "kind": .string("allow_always"), "name": .string("Allow for this session")]))
        expectEqual(session.label, "本次会话允许")
    }

    func testProjectCreationPreservesExistingFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("plaude-project-check-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("research.md")
        try "original research".write(to: source, atomically: true, encoding: .utf8)
        let project = try ProjectFolderCreation.create(name: "新项目", parent: root, instructions: "Use Chinese.", files: [source])
        expectEqual(try String(contentsOf: project.appendingPathComponent("AGENTS.md")), "Use Chinese.\n")
        expectEqual(try String(contentsOf: project.appendingPathComponent("research.md")), "original research")
        expectEqual(try String(contentsOf: source), "original research")
        for name in ["新项目", "../escape", "."] {
            do { _ = try ProjectFolderCreation.create(name: name, parent: root, instructions: "replace", files: []); preconditionFailure("Existing or escaping project accepted") }
            catch { }
        }
        do { _ = try ProjectFolderCreation.create(name: "conflict", parent: root, instructions: "", files: [source, source]); preconditionFailure("Duplicate attachments accepted") }
        catch { }
        expectEqual(try String(contentsOf: project.appendingPathComponent("AGENTS.md")), "Use Chinese.\n")
        expectEqual(try fm.contentsOfDirectory(atPath: root.path).sorted(), ["research.md", "新项目"].sorted())
        print("PASS: transactional project creation and overwrite protection")
    }
    func testTypedToolResultsSurviveACPReplayIDs() {
        for (alias,name,label) in [("clawd_control_computer","computer_use","操作电脑"),("clawd_control_browser","ego_browser","操作网页")] {
            let control=TranscriptItem(kind:.tool,title:alias,status:"in_progress")
            expectEqual(control.toolName,name);expectEqual(control.friendlyToolName,label)
        }
        let rows: JSON = .array([.object(["ordinal": .number(0), "toolName": .string("skills_list"), "occurrence": .number(0), "presentation": .object(["type": .string("skills"), "skills": .array([.object(["name": .string("real-skill")])])])])])
        let items = [TranscriptItem(id: "user", kind: .user, text: "技能"), TranscriptItem(id: "replay-id", kind: .tool, title: "skills_list", status: "completed"), TranscriptItem(id: "failed-id", kind: .tool, title: "skills_list", status: "failed")]
        let result = ToolPresentationIndex.project(items: items, records: rows)
        expectEqual(result["replay-id"]?["skills"].array.first?["name"].string, "real-skill")
        expectEqual(result.count, 1)
        expectEqual(ToolPresentationIndex.project(items: [TranscriptItem(kind: .user), TranscriptItem(kind: .user)] + Array(items.dropFirst()), records: rows).count, 0)
        let taskPayload: JSON = .object(["type": .string("tasks"), "items": .array([.object(["content": .string("Check the output"), "status": .string("completed")])])])
        for name in ["todo_list", "todo"] {
            let tasks: JSON = .array([.object(["ordinal": .number(0), "toolName": .string(name), "occurrence": .number(0), "presentation": taskPayload])])
            let replay = [TranscriptItem(kind: .user), TranscriptItem(id: "task-replay", kind: .tool, title: name, status: "completed")]
            expectEqual(ToolPresentationIndex.project(items: replay, records: tasks)["task-replay"], taskPayload)
        }
        for status in ["completed", "failed"] {
            let image: JSON = .object(["type": .string("image_generation"), "status": .string(status), "path": .string("/workspace/Images/generated.png")])
            let records: JSON = .array([.object(["ordinal": .number(0), "toolName": .string("image_generate"), "occurrence": .number(0), "presentation": image])])
            let replay = [TranscriptItem(kind: .user), TranscriptItem(id: "image-replay", kind: .tool, title: "image_generate", status: status)]
            expectEqual(ToolPresentationIndex.project(items: replay, records: records)["image-replay"], image)
            expectEqual(ToolPresentationIndex.project(items: [TranscriptItem(kind: .user)] + replay, records: records).count, 0)
        }
    }
    func testPopoverAvoidsViewportClipping() {
        for width: Double in [420, 640, 980, 1440] {
            for height: Double in [360, 580, 820] {
                for amount: Double in [46, 88, 310, 900] {
                    let window = CGSize(width: width, height: height), anchor = CGRect(x: width - 60, y: height - 30, width: 20, height: 24)
                    let frame = PopoverGeometry.frame(window: window, anchor: anchor, ideal: CGSize(width: 360, height: amount))
                    precondition(frame.minX >= 16 && frame.maxX <= width - 16 && frame.minY >= 16 && frame.maxY <= height - 16)
                    precondition(frame.height <= 640 && frame.maxY <= anchor.minY - 8)
                    for x: Double in [20, width - 280] {
                        let side = PopoverGeometry.sideFrame(window: window, anchor: CGRect(x: x, y: height - 100, width: 240, height: 30), ideal: CGSize(width: 330, height: amount))
                        precondition(side.minX >= 16 && side.maxX <= width - 16 && side.minY >= 16 && side.maxY <= height - 16)
                    }
                }
            }
        }
        let window = CGSize(width: 980, height: 677), anchor = CGRect(x: 900, y: 640, width: 20, height: 24)
        let closed = PopoverGeometry.frame(window: window, anchor: anchor, ideal: CGSize(width: 360, height: 88))
        let opened = PopoverGeometry.frame(window: window, anchor: anchor, ideal: CGSize(width: 360, height: 310))
        expectEqual(closed.maxY, opened.maxY); expectEqual(opened.minY < closed.minY, true)
        let flipped = PopoverGeometry.frame(window: window, anchor: CGRect(x: 8, y: 20, width: 20, height: 24), ideal: CGSize(width: 360, height: 310))
        expectEqual(flipped.minY, 52)
    }
    func testContextUsageSnapshot() {
        let value = ContextUsageSnapshot(.object(["context_used": .number(50400), "context_max": .number(1000000), "context_estimated": .bool(true), "categories": .array([
            .object(["id": .string("tools"), "label": .string("Tools"), "tokens": .number(3000)]),
            .object(["id": .string("conversation"), "label": .string("Conversation"), "tokens": .number(40000)]),
            .object(["id": .string("invalid"), "tokens": .number(-3)])
        ])]))
        expectEqual(value.categories.map(\.id), ["conversation", "tools"])
        expectEqual(value.maximum, 1000000); expectEqual(value.used, 50400); expectEqual(value.estimated, true)
        expectEqual(ContextUsageSnapshot.compact(value.used), "50.4k"); expectEqual(ContextUsageSnapshot.compact(value.maximum), "1M")
        expectEqual(ContextUsageSnapshot(.null).fraction, 0)
    }
    func testCompressionAcknowledgements() throws {
        for text in ["Context compressed: 30 -> 8 messages", "Compressed: 30 → 8 messages", "Compressed with fallback: 30 → 8 messages"] {
            expectEqual(try ContextCompressionReply(text).changed, true)
        }
        for text in ["Nothing to compress — conversation is empty.", "No changes from compression: 0 messages\nApprox request size: ~0 tokens (unchanged)"] {
            expectEqual(try ContextCompressionReply(text).changed, false)
        }
        for text in ["Compression failed: timeout", "Compression aborted: 30 messages preserved", "Compression refused (summary would grow the conversation): 30 messages preserved", "Context compression not available for this agent.", ""] {
            do { _ = try ContextCompressionReply(text); preconditionFailure("Refused compression was accepted") } catch { }
        }
    }
    func testGitChangesAndLiteralPaths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-git-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func git(_ args: [String]) throws {
            let process = Process(), pipe = Pipe(); process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", root.path] + args; process.standardOutput = pipe; process.standardError = pipe
            try process.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
            if process.terminationStatus != 0 { throw RPCError(String(decoding: data, as: UTF8.self)) }
        }
        try git(["init", "-b", "main"])
        let literal = "[draft]\nfile.txt"
        try "before\n".write(to: root.appendingPathComponent(literal), atomically: true, encoding: .utf8)
        try "remove me\n".write(to: root.appendingPathComponent("delete.txt"), atomically: true, encoding: .utf8)
        try git(["add", "."]); try git(["-c", "user.name=Plaude Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", "commit", "-m", "fixture"])
        try "staged\n".write(to: root.appendingPathComponent(literal), atomically: true, encoding: .utf8); try git(["--literal-pathspecs", "add", "--", literal])
        try "after\nextra\n".write(to: root.appendingPathComponent(literal), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: root.appendingPathComponent("delete.txt"))
        try "new\n".write(to: root.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
        try Data([0, 1, 2]).write(to: root.appendingPathComponent("binary.png"))
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("link.txt").path, withDestinationPath: "/etc/hosts")
        let snapshot = try GitRepository.snapshot(root: root.path)!
        expectEqual(snapshot.branch, "main"); expectEqual(snapshot.changes.count, 5)
        let changed = snapshot.changes.first { $0.path == literal }!
        expectEqual(changed.status, "MM"); expectEqual(changed.additions, 2); expectEqual(changed.deletions, 1)
        let patch = try GitRepository.patch(changed, root: root.path)
        expectEqual(patch.contains("+after"), true); expectEqual(patch.contains("-before"), true)
        let new = snapshot.changes.first { $0.path == "new.txt" }!
        expectEqual(try GitRepository.patch(new, root: root.path).contains("+new"), true)
        expectEqual(snapshot.changes.first { $0.path == "binary.png" }?.binary, true)
        expectEqual(try GitRepository.patch(snapshot.changes.first { $0.path == "link.txt" }!, root: root.path), "Symbolic link → /etc/hosts")
        do { _ = try GitRepository.scopedFile("../escape", root: root.path); preconditionFailure("Escaping path accepted") } catch {}
        let second = root.appendingPathComponent("unborn"); try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try "file\n".write(to: second.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        // Independent unborn index: this must not require an existing HEAD.
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/git"); process.arguments = ["-C", second.path, "init", "-q"]; try process.run(); process.waitUntilExit()
        expectEqual(try GitRepository.snapshot(root: second.path)?.additions, 1)
    }
    func testCodeUsageAndDateRanges() {
        let now = Date(timeIntervalSince1970: 1_792_435_200)
        let earlier = now.addingTimeInterval(-40 * 86400), recent = now.addingTimeInterval(-2 * 86400)
        let counts = TokenUsage(wire: .object(["inputTokens": .number(100), "outputTokens": .number(20)]))!
        expectEqual(counts.total, 120)
        let cached = TokenUsage(wire: .object(["inputTokens": .number(63), "outputTokens": .number(158), "totalTokens": .number(45044)]))!
        expectEqual(cached.input, 44886)
        let before = TokenUsage(input: 29847, output: 135, total: 29982)
        expectEqual(cached.delta(since: before), TokenUsage(input: 15039, output: 23, total: 15062))
        expectEqual(counts.delta(since: cached), counts)
        expectEqual(TokenUsage(wire: .object(["input_tokens": .number(80), "output_tokens": .number(10), "total_tokens": .number(90)]))?.total, 90)
        expectEqual(TokenUsage(wire: .object(["used": .number(99999), "size": .number(200000)])), nil)
        let samples = [CodeUsageSample(timestamp: earlier.timeIntervalSince1970, model: "earlier", usage: counts), CodeUsageSample(timestamp: recent.timeIntervalSince1970, model: "recent", usage: counts)]
        let record = CodeActivityRecord(messageCount: 4, totalTokens: 240, messageTimes: [earlier.timeIntervalSince1970, earlier.timeIntervalSince1970 + 1, recent.timeIntervalSince1970, recent.timeIntervalSince1970 + 1], usageSamples: samples)
        let week = CodeStats(records: [record], days: 7, now: now)
        expectEqual(week.sessions, 1); expectEqual(week.messages, 2); expectEqual(week.total, 120)
        expectEqual(week.activeDays, 1); expectEqual(week.models.map(\.name), ["recent"])
        expectEqual(week.chartDays.count, 7)
        let all = CodeStats(records: [record], days: 0, now: now)
        expectEqual(all.messages, 4); expectEqual(all.total, 240); expectEqual(all.activeDays, 2)
        let legacy = CodeActivityRecord(messageCount: 4, totalTokens: 1000, model: "legacy", updatedAt: ISO8601DateFormatter().string(from: recent), messageTimes: record.messageTimes)
        let legacyWeek = CodeStats(records: [legacy], days: 7, now: now)
        expectEqual(legacyWeek.total, 0); expectEqual(legacyWeek.partialTokens, true)
        expectEqual(CodeStats(records: [legacy], days: 0, now: now).total, 1000)
    }
    func testIsolatedWorktreePreservesDirtySource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-worktree-check-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source"), isolated = root.appendingPathComponent("isolated")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        func git(_ args: [String]) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git"); process.arguments = ["-C", source.path] + args
            process.standardOutput = pipe; process.standardError = pipe; try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw RPCError(String(decoding: data, as: UTF8.self)) }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        _ = try git(["init", "-b", "main"])
        try "committed\n".write(to: source.appendingPathComponent("tracked.txt"), atomically: true, encoding: .utf8)
        _ = try git(["add", "tracked.txt"])
        _ = try git(["-c", "user.name=Plaude Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", "commit", "-m", "fixture"])
        try "dirty user edit\n".write(to: source.appendingPathComponent("tracked.txt"), atomically: true, encoding: .utf8)
        try "untracked\n".write(to: source.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
        let before = try git(["status", "--porcelain"])
        expectEqual(try CodeWorktree.create(root: source.path, destination: isolated), isolated.path)
        expectEqual(try git(["branch", "--show-current"]), "main")
        expectEqual(try git(["status", "--porcelain"]), before)
        expectEqual(try String(contentsOf: isolated.appendingPathComponent("tracked.txt")), "committed\n")
        expectEqual(FileManager.default.fileExists(atPath: isolated.appendingPathComponent("new.txt").path), false)
        _ = try git(["worktree", "remove", isolated.path])
    }
    func expectEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "", file: StaticString = #file, line: UInt = #line) {
        precondition(lhs == rhs, "Expected \(rhs), got \(lhs). \(message)", file: file, line: line)
    }
    func expectThrows<T>(_ action: () throws -> T, file: StaticString = #file, line: UInt = #line) {
        do { _ = try action(); preconditionFailure("Expected a thrown error", file: file, line: line) }
        catch { }
    }

    func testConfirmedQuestionBatchRejectsStaleOrPartialForms() {
        let input: JSON = .object(["questions": .array([.object(["question": .string("Color?")]), .object(["question": .string("Elements?")])])])
        let replies: [JSON] = [.object(["question": .string("Color?"), "answer": .string("Dark")]), .object(["question": .string("Elements?"), "answer": .array([.string("Title"), .string("Button")])])]
        expectEqual(QuestionBatch.confirmed(input: input, replies: replies, pending: "Color?")?["Elements?"], .array([.string("Title"), .string("Button")]))
        expectEqual(QuestionBatch.confirmed(input: input, replies: Array(replies.prefix(1)), pending: "Color?"), nil)
        expectEqual(QuestionBatch.confirmed(input: input, replies: replies.reversed(), pending: "Color?"), nil)
        expectEqual(QuestionBatch.confirmed(input: input, replies: replies, pending: "Another turn?"), nil)
        let malformed: [JSON] = [replies[0], .object(["question": .string("Elements?"), "answer": .object(["run": .string("command")])])]
        expectEqual(QuestionBatch.confirmed(input: input, replies: malformed, pending: "Color?"), nil)
    }
    func testPolishedQuestionHistoryRestoresActualAnswers() {
        let report = """
        clarify result
        - **responses:** 2 items
          1.
            - **question:** 配色？
            - **status:** answered
            - **user_response:** 深色
          2.
            - **question:** 元素？
            - **user_response:** 2 items
              1. 标题
              2. 按钮
        - **outcome:** submitted
        """
        let item = TranscriptItem(kind: .tool, title: "clarify", status: "completed", content: [.object(["type": .string("content"), "content": .object(["type": .string("text"), "text": .string(report)])])])
        expectEqual(item.questionAnswers.map(\.question), ["配色？", "元素？"])
        expectEqual(item.questionAnswers.map(\.answer), ["深色", "标题、按钮"])
        let prose = TranscriptItem(kind: .assistant, content: item.content)
        expectEqual(prose.questionAnswers.count, 0, "Never treat assistant prose as a confirmed form response")
    }

    func testRealQuestionSchemaAndTranscriptPlacement() {
        let params: JSON = .object(["sessionId": .string("s"), "mode": .string("form"), "message": .string("Choose"), "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("array"), "items": .object(["type": .string("string"), "enum": .array([.string("A"), .string("B")])])])])])])
        let request = UserQuestionRequest(rpcID: .string("rpc"), params: params)!
        expectEqual(request.multiple, true); expectEqual(request.choices, ["A", "B"])
        expectEqual(request.result(answer: .array([.string("B")]))["content"]["answer"], .array([.string("B")]))
        expectEqual(request.result(answer: nil)["action"].string, "decline")
        let result: JSON = .object(["responses": .array([.object(["question": .string("Choose"), "user_response": .array([.string("A"), .string("B")])])])])
        let item = TranscriptItem(kind: .tool, title: "clarify", status: "completed", content: [.object(["type": .string("content"), "content": .object(["type": .string("text"), "text": .string(result.pretty)])])])
        expectEqual(item.questionAnswers.first?.answer, "A、B")
        let turn = ConversationTurn.group([item, .init(kind: .assistant, text: "Answer")])[0]
        expectEqual(turn.segments.map(\.kind), [.question, .response], "Questions are not buried inside the activity rail")
        var wire = Transcript()
        wire.apply(.object(["sessionUpdate": .string("tool_call"), "toolCallId": .string("q"), "title": .string("clarify: Choose"), "status": .string("in_progress"), "content": .array([.object(["type": .string("content"), "content": .object(["type": .string("text"), "text": .string("{\"questions\":[{\"question\":\"Choose\",\"choices\":[\"A\",\"B\"]}]}")])])])]))
        expectEqual(wire.items[0].input["questions"].array.count, 1, "Pi polished tools carry structured start content instead of rawInput")
        wire.apply(.object(["sessionUpdate": .string("tool_call"), "toolCallId": .string("w"), "title": .string("write_file: truncated preview"), "status": .string("in_progress"), "locations": .array([.object(["path": .string("/tmp/parity.html")])])]))
        wire.apply(.object(["sessionUpdate": .string("tool_call_update"), "toolCallId": .string("w"), "status": .string("completed"), "content": .array([])]))
        expectEqual(wire.items[1].toolFilePath, "/tmp/parity.html", "Retain actual ACP locations after completion replaces content")
        expectEqual(try! QuestionToolsets.enabled(.null), ["pi-acp", "clarify"])
        expectEqual(try! QuestionToolsets.enabled(.array([.string("custom")])), ["custom", "clarify"])

        // Multi-type schemas: custom-other, numeric/range, boolean, secret, date, and multi-field forms.
        let singleChoiceParams: JSON = .object(["sessionId": .string("s"), "mode": .string("form"), "message": .string("Framework"),
            "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("string"), "enum": .array([.string("React"), .string("Vue")])])])])])
        let singleChoice = UserQuestionRequest(rpcID: .number(1), params: singleChoiceParams)!
        expectEqual(singleChoice.inputKind, "single")
        expectEqual(singleChoice.allowCustom, true)
        expectEqual(singleChoice.acceptsAnswer(.string("Svelte")), true, "Custom free-text answer should be allowed when choices exist")
        expectEqual(singleChoice.acceptsAnswer(.string("   ")), false)
        expectEqual(singleChoice.acceptsAnswer(.string("bad\0text")), false)

        let numberParams: JSON = .object(["sessionId": .string("s"), "mode": .string("form"), "message": .string("Workers"),
            "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("integer"), "minimum": .number(1), "maximum": .number(16), "unit": .string("threads")])])])])
        let numberRequest = UserQuestionRequest(rpcID: .number(2), params: numberParams)!
        expectEqual(numberRequest.inputKind, "integer")
        expectEqual(numberRequest.acceptsAnswer(.number(8)), true)
        expectEqual(numberRequest.acceptsAnswer(.string("8")), true)
        expectEqual(numberRequest.acceptsAnswer(.number(8.5)), false)
        expectEqual(numberRequest.acceptsAnswer(.number(20)), false)
        expectEqual(numberRequest.result(answer: .string("8"))["content"]["answer"], .number(8))

        let boolParams: JSON = .object(["sessionId": .string("s"), "mode": .string("form"), "message": .string("Overwrite?"),
            "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("boolean")])])])])
        let boolRequest = UserQuestionRequest(rpcID: .number(3), params: boolParams)!
        expectEqual(boolRequest.inputKind, "boolean")
        expectEqual(boolRequest.acceptsAnswer(.bool(true)), true)
        expectEqual(boolRequest.acceptsAnswer(.string("yes")), false)

        let secretParams: JSON = .object(["sessionId": .string("s"), "mode": .string("form"), "message": .string("Token"),
            "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("string"), "format": .string("password")])])])])
        let secretRequest = UserQuestionRequest(rpcID: .number(4), params: secretParams)!
        expectEqual(secretRequest.inputKind, "secret")
        expectEqual(secretRequest.isSecret, true)
        expectEqual(UserQuestionRequest.displayAnswer(.string("sk-secret"), secret: true), "••••••")

        let formParams: JSON = .object(["sessionId": .string("s"), "mode": .string("form"), "message": .string("Server settings"),
            "requestedSchema": .object([
                "properties": .object([
                    "host": .object(["type": .string("string"), "title": .string("Host")]),
                    "port": .object(["type": .string("integer"), "minimum": .number(1), "maximum": .number(65535)]),
                    "tls": .object(["type": .string("boolean")])
                ]),
                "required": .array([.string("host"), .string("port")])
            ])])
        let formRequest = UserQuestionRequest(rpcID: .number(5), params: formParams)!
        expectEqual(formRequest.isMultiField, true)
        expectEqual(formRequest.inputKind, "form")
        let validForm: JSON = .object(["host": .string("localhost"), "port": .number(8080), "tls": .bool(true)])
        expectEqual(formRequest.acceptsAnswer(validForm), true)
        expectEqual(formRequest.acceptsAnswer(.object(["host": .string("localhost")])), false, "Missing required port")
        expectEqual(formRequest.acceptsAnswer(.object(["host": .string("localhost"), "port": .number(8080), "unknown": .string("x")])), false)
        expectEqual(formRequest.result(answer: validForm)["content"], validForm)
    }
    func testComponentInteractionsRestoreOriginalGeometry() {
        for action in ClawdComponentAction.allCases {
            for partner in [true, false] {
                let original = ClawdComponentMotion(action: action, progress: 0, travel: CGSize(width: 90, height: -16), partner: partner)
                expectEqual(original.offset, .zero)
                expectEqual(original.scale, CGSize(width: 1, height: 1))
                expectEqual(original.rotation, 0)
                expectEqual(original.visible, 1)
            }
        }
        let travel = CGSize(width: 90, height: -16)
        let first = ClawdComponentMotion(action: .swap, progress: 1, travel: travel)
        let second = ClawdComponentMotion(action: .swap, progress: 1, travel: travel, partner: true)
        precondition(abs(first.offset.width + second.offset.width) < 0.001 && abs(first.offset.height + second.offset.height) < 0.001)
        expectEqual(ClawdComponentMotion(action: .wipe, progress: 1).visible, 0)
    }
    func testSkillCatalogLoadingAndInvalidation() async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("plaude-skills-" + UUID().uuidString)
        let skill = root.appendingPathComponent("category/sample"), nested = skill.appendingPathComponent("assets/nested")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let outside = fm.temporaryDirectory.appendingPathComponent("plaude-outside-" + UUID().uuidString)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root); try? fm.removeItem(at: outside) }
        let document = skill.appendingPathComponent("SKILL.md")
        try "---\nname: Sample\ndescription: >-\n  First line\n  second line\nauthor: Team\n---\n".appending(String(repeating: "文", count: 50000)).write(to: document, atomically: true, encoding: .utf8)
        try "---\nname: Not a nested skill\n---".write(to: nested.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Outside\n---".write(to: outside.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("external"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("cycle"), withDestinationURL: root)
        let cache = SkillCatalogCache()
        async let first = cache.records(root: root, discover: true, revision: 0)
        async let concurrent = cache.records(root: root, discover: true, revision: 0)
        let (entries, other) = await (first, concurrent)
        expectEqual(entries.map(\.name), ["Sample"])
        expectEqual(other.map(\.id), entries.map(\.id))
        expectEqual(entries.first?.description, "First line second line")
        expectEqual(entries.first?.identifier, "official/category/sample")
        try "---\nname: Updated\n---".write(to: document, atomically: true, encoding: .utf8)
        let warm = await cache.records(root: root, discover: true, revision: 0)
        expectEqual(warm.map(\.name), ["Sample"], "Re-entering uses the existing snapshot without scanning again")
        let refreshed = await cache.records(root: root, discover: true, revision: 1)
        expectEqual(refreshed.map(\.name), ["Updated"], "An installation revision invalidates the catalogue")
    }
    func testCodeCompanionRoutesStayOnWorkbench() {
        for width in [280.0, 420, 900] {
            let bounds = CGRect(x: 288, y: 0, width: width, height: 540)
            let rim = CGRect(x: 308, y: 420, width: width - 40, height: 42)
            let bench = CodeCompanionRoute(rim: rim, bounds: bounds)
            for target in [rim, CGRect(x: 320, y: 388, width: 100, height: 24), CGRect(x: rim.maxX - 170, y: 470, width: 100, height: 24)] {
                let end = bench.destination(target: target, patrol: target == rim)
                for path in [bench.route(from: bench.dock, to: end), bench.route(from: end, to: bench.dock)] {
                    precondition(path.first != nil && path.last != nil)
                    for point in path { precondition(bounds.insetBy(dx: 29.9, dy: 23.9).contains(point), "Actor must remain inside the Code pane") }
                    precondition(path.allSatisfy { abs($0.y - bench.dock.y) <= 72 }, "A Code scene stays on the workbench instead of flying over the dashboard")
                }
                expectEqual(bench.route(from: end, to: bench.dock).last, bench.dock)
            }
        }
    }
    func testSuggestionPanelReservesComposerSpace() {
        for viewport in [0.0, 80, 120, 260, 492, 680, 900] {
            for preferred in [0.0, 90, 250, 600] {
                let height = SuggestionPanelLayout.height(preferred: preferred, viewport: viewport)
                precondition(height >= 0 && height <= viewport && height <= preferred)
                if viewport >= 400 { precondition(height <= viewport * 0.42) }
            }
        }
        expectEqual(SuggestionPanelLayout.height(preferred: 250, viewport: 680), 250)
    }
    func testTaskActivityUsesObservedToolsAndExistingFiles() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("plaude-activity-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let input = root.appendingPathComponent("notes.txt"), output = root.appendingPathComponent("result.html"), failed = root.appendingPathComponent("failed.txt")
        for url in [input, output, failed] { try "fixture".write(to: url, atomically: true, encoding: .utf8) }
        let items: [TranscriptItem] = [
            .init(kind: .user, content: [.object(["type": .string("resource_link"), "uri": .string(input.absoluteString)])]),
            .init(kind: .tool, title: "read_file", status: "completed", input: .object(["path": .string("notes.txt")])),
            .init(kind: .tool, title: "read_file", status: "completed", input: .object(["path": .string("notes.txt")])),
            .init(kind: .tool, title: "write_file", status: "completed", input: .object(["path": .string("result.html")])),
            .init(kind: .tool, title: "write_file", status: "failed", input: .object(["path": .string("failed.txt")])),
            .init(kind: .tool, title: "web_extract", status: "completed", input: .object(["url": .string("https://example.com/source")])),
            .init(kind: .tool, title: "web_extract", status: "completed", input: .object(["url": .string("https://example.com/source")]))
        ]
        let activity = TaskActivitySnapshot(items: items, workspace: root.path, attachments: [input])
        expectEqual(activity.outputs.map(\.url), [output], "Inputs and failed writes must not become generated files")
        expectEqual(activity.references.filter { $0.url == input }.count, 1)
        expectEqual(activity.tools.first { $0.name == "read_file" }?.count, 2)
        expectEqual(activity.sources.map(\.absoluteString), ["https://example.com/source"])
        let empty = TaskActivitySnapshot(items: [], workspace: root.path)
        expectEqual(empty.outputs.count + empty.references.count + empty.sources.count + empty.tools.count, 0)
    }
    func testWorkspaceBrowserMatchesAndBoundaries() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("plaude-browser-" + UUID().uuidString), outside = fm.temporaryDirectory.appendingPathComponent("plaude-outside-" + UUID().uuidString)
        try fm.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root); try? fm.removeItem(at: outside) }
        try "first\nneedle in content\nlast".write(to: root.appendingPathComponent("src/example.txt"), atomically: true, encoding: .utf8)
        try "needle".write(to: outside.appendingPathComponent("private.txt"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("external"), withDestinationURL: outside)
        try Data([0, 1, 2]).write(to: root.appendingPathComponent("binary.dat"))
        let listing = WorkspaceBrowser.entries(folder: root.path, root: root.path)
        precondition(listing.first?.name == "src" && !listing.contains { ["node_modules", "external"].contains($0.name) })
        let paths = WorkspaceBrowser.search("example", root: root.path)
        expectEqual(paths.entries.map(\.relativePath), ["src/example.txt"])
        let matches = WorkspaceBrowser.search("?needle", root: root.path)
        expectEqual(matches.entries.count, 1); expectEqual(matches.entries.first?.matchLine, 2)
        precondition(WorkspaceBrowser.scoped(outside.path, root: root.path) == nil)
        let skills = TaskActivitySnapshot(items: [
            .init(kind: .tool, title: "skills_view", status: "completed", input: .object(["name": .string("frontend-design")])),
            .init(kind: .tool, title: "skills_view", status: "completed", input: .object(["name": .string("frontend-design")])),
            .init(kind: .tool, title: "skills_view", status: "failed", input: .object(["name": .string("failed-skill")]))
        ], workspace: root.path)
        expectEqual(skills.skills, ["frontend-design"])
    }
    func testEffortTrackingDetentsAndRelease() {
        var previous = 0.0
        for step in 0...7000 {
            let value = EffortDetents.magnetized(Double(step) / 1000)
            precondition(value >= previous && value <= 7 && value - previous < 0.003, "Pointer tracking must stay continuous and monotonic across every detent")
            previous = value
        }
        for index in 0..<ReasoningState.levels.count {
            var drag = EffortDetents(value: Double(index))
            drag.begin(pointer: Double(index) + 0.12, grabbingThumb: true)
            expectEqual(drag.displayValue, Double(index), "Grabbing the edge of the thumb must not jump")
            drag.move(pointer: Double(index) + 0.32)
            expectEqual(drag.settle(), min(7, index))
            var click = EffortDetents(value: 0)
            click.begin(pointer: Double(index), grabbingThumb: false)
            expectEqual(click.settle(), index, "Every track mark must be directly selectable")
        }
        var drag = EffortDetents(value: 3)
        drag.begin(pointer: 3, grabbingThumb: true)
        for point in [3.49, 3.51, 3.48, 3.54] { drag.move(pointer: point); expectEqual(drag.selected, 3) }
        drag.move(pointer: 3.57); expectEqual(drag.selected, 4)
        for point in [3.51, 3.48, 3.54] { drag.move(pointer: point); expectEqual(drag.selected, 4) }
        expectEqual(drag.settle(), 4)
        drag.move(pointer: -10); expectEqual(drag.settle(), 0)
        drag.move(pointer: 100); expectEqual(drag.settle(), 7)
        var wheel = EffortDetents(value: 0)
        for _ in 0..<50 { wheel.scroll(by: 0.02) }
        expectEqual(wheel.settle(), 1, "Fine wheel deltas must accumulate instead of sticking inside a magnetic well")
        var codexRange = EffortDetents(value: 0, maximum: 5)
        codexRange.begin(pointer: 5, grabbingThumb: false)
        expectEqual(codexRange.settle(), 5, "Custom effort ranges must reach their full right detent")
        codexRange.move(pointer: 100)
        expectEqual(codexRange.settle(), 5, "Custom effort ranges must clamp at their own maximum")
    }
    func testEveryUTF8PartitionAndMultipleFrames() throws {
        let first: JSON = .object(["jsonrpc": .string("2.0"), "method": .string("session/update"), "text": .string("中文🙂测试")])
        let second: JSON = .object(["id": .number(2), "result": .object([:])])
        let encoder = JSONEncoder()
        var bytes = try encoder.encode(first); bytes.append(10); bytes.append(try encoder.encode(second)); bytes.append(10)
        for split in 0...bytes.count {
            var framer = RPCFramer()
            let a = try framer.append(Data(bytes.prefix(split)))
            let b = try framer.append(Data(bytes.dropFirst(split)))
            expectEqual(a + b, [first, second], "Failed at byte \(split)")
        }
    }
    func testInvalidProtocolOutputFailsExplicitly() {
        var framer = RPCFramer()
        expectThrows { try framer.append(Data("not json\n".utf8)) }
    }
    func testConfirmedApprovalModesAndPlanningCommands() throws {
        for mode in ApprovalMode.allCases {
            expectEqual(try ApprovalState(reply: "Approval mode: \(mode.rawValue) (persistent profile setting).").mode, mode)
        }
        for refusal in ["Approval mode remains manual; the requested value did not become effective.", "Approval mode is managed and cannot be changed.", "Usage: /approvals [manual|smart|off]", "Approval mode: default", "Approval mode: smartish", "Failed to save: Approval mode: off"] {
            expectThrows { try ApprovalState(reply: refusal) }
        }
        expectEqual(CodePrompt.text("分析项目\n给出实现步骤", planning: true), "分析项目\n给出实现步骤")
        expectEqual(CodePrompt.text("", planning: true), "")
        expectEqual(CodePrompt.text("/plan 分析项目", planning: true), "分析项目")
        for command in ["/skill:review", "/example"] {
            expectEqual(CodePrompt.text(command, planning: true), command, "Explicit Pi controls must not become plan content")
        }
        expectEqual(CodePrompt.text("实现功能", planning: false), "实现功能")
    }
    func testBlankCRLFDoesNotBreakFrameParsing() throws {
        var framer = RPCFramer()
        expectEqual(try framer.append(Data("\r\n  \n{\"id\":1}\r\n".utf8)), [.object(["id": .number(1)])])
    }
    func testInterleavedToolsPreserveInputAndStatus() {
        var t = Transcript()
        t.apply(.object(["sessionUpdate": .string("tool_call"), "toolCallId": .string("one"), "title": .string("terminal: pwd"), "status": .string("in_progress"), "rawInput": .object(["command": .string("pwd")])]))
        t.apply(.object(["sessionUpdate": .string("tool_call"), "toolCallId": .string("two"), "title": .string("read_file: a"), "status": .string("in_progress")]))
        t.apply(.object(["sessionUpdate": .string("tool_call_update"), "toolCallId": .string("one"), "status": .string("completed"), "content": .array([.object(["type": .string("content"), "content": .object(["type": .string("text"), "text": .string("/tmp")])])])]))
        expectEqual(t.items.count, 2)
        expectEqual(t.items[0].input["command"].string, "pwd")
        expectEqual(t.items[0].title, "terminal: pwd")
        expectEqual(t.items[0].status, "completed")
        expectEqual(t.items[1].status, "in_progress")
    }
    func testStableMessageIDsAndTurnBoundaries() {
        var t = Transcript(); t.user("first")
        func chunk(_ text: String, _ id: String = "", _ kind: String = "agent_message_chunk") -> JSON {
            .object(["sessionUpdate": .string(kind), "messageId": .string(id), "content": .object(["type": .string("text"), "text": .string(text)])])
        }
        t.apply(chunk("thought", "a", "agent_thought_chunk"))
        t.apply(chunk("hello", "a")); t.apply(chunk(" world", "a")); t.apply(chunk("second reply", "b"))
        t.endTurn(); t.user("next"); t.apply(chunk("third"))
        expectEqual(t.items.map(\.text), ["first", "thought", "hello world", "second reply", "next", "third"])
        expectEqual(Set(t.items.map(\.id)).count, t.items.count)
    }
    func testReplayedUsersRemainSeparateAndUsageIsAuthoritative() {
        var t = Transcript()
        let user: JSON = .object(["sessionUpdate": .string("user_message_chunk"), "content": .object(["type": .string("text"), "text": .string("hello")])])
        t.apply(user); t.apply(user)
        t.apply(.object(["sessionUpdate": .string("usage_update"), "size": .number(200_000), "used": .number(2048)]))
        t.apply(.object(["sessionUpdate": .string("plan"), "entries": .array([.object(["content": .string("Review"), "status": .string("completed")])])]))
        expectEqual(t.items.count, 2); expectEqual(t.usedTokens, 2048); expectEqual(t.contextSize, 200_000)
        expectEqual(t.plan.count, 1)
    }
    func testOriginalCLITerminalCursorAndUTF8() {
        var screen = TerminalScreen(columns: 12, rows: 4)
        screen.consume(Data("stale\u{1b}[2J\u{1b}[HProvider\r\n> model one".utf8))
        screen.consume(Data("\u{1b}[2;3Hnew\u{1b}[K".utf8))
        expectEqual(screen.cells[0].joined(), "Provider    ")
        expectEqual(screen.cells[1].joined(), "> new       ")
        let bytes = Data("中文".utf8)
        screen.consume(Data("\u{1b}[3;1H".utf8))
        screen.consume(Data(bytes.prefix(2))); screen.consume(Data(bytes.dropFirst(2)))
        expectEqual(screen.cells[2].joined(), "中文        ")
    }
    func testTurnProjectionAndOrphanPermissionUpdates() {
        var transcript = Transcript()
        transcript.apply(.object(["sessionUpdate": .string("tool_call_update"), "toolCallId": .string("permission-only"), "status": .string("completed")]))
        expectEqual(transcript.items.count, 0)
        transcript.user("Inspect project")
        transcript.items.append(.init(kind: .thought, text: "I will read the project instructions."))
        transcript.items.append(.init(kind: .tool, title: "skill_view: review", status: "completed", input: .object(["name": .string("review")])) )
        transcript.items.append(.init(kind: .assistant, text: "Here are the findings."))
        let turns = ConversationTurn.group(transcript.items)
        expectEqual(turns.count, 1)
        expectEqual(turns[0].activity.count, 2)
        expectEqual(turns[0].answer.map(\.text), ["Here are the findings."])
        expectEqual(turns[0].activity[1].isSkill, true)
        expectEqual(turns[0].activity[1].toolSubject, "review")
    }
    func testIndependentRuntimeRejectsInheritedCredentialsAndSharedCLI() {
        let poisoned = ["HOME": "/shared/home", "PI_HOME": "/shared/pi", "PI_PROFILE": "yukino", "PATH": "/shared/bin", "OPENAI_API_KEY": "sentinel", "ANTHROPIC_API_KEY": "sentinel", "PYTHONPATH": "/shared/python", "SSH_AUTH_SOCK": "/shared/ssh", "HTTPS_PROXY": "http://127.0.0.1:7890"]
        let env = PiRuntime.environment(interactive: true, inheriting: poisoned)
        expectEqual(env["HOME"], PiRuntime.userHome.path)
        expectEqual(env["PI_HOME"], nil)
        expectEqual(env["PI_CODING_AGENT_DIR"], PiRuntime.home.appendingPathComponent("agent").path)
        expectEqual(env["PI_CODING_AGENT_SESSION_DIR"], PiRuntime.sessions.path)
        for key in ["PI_PROFILE", "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "PYTHONPATH", "SSH_AUTH_SOCK"] { expectEqual(env[key], nil) }
        expectEqual(env["PATH"]?.contains("/shared/"), false)
        expectEqual(env["HTTPS_PROXY"], PlaudeEdition.isPublic ? nil : poisoned["HTTPS_PROXY"])
        expectEqual(env["TERM"], "xterm-256color")
        expectThrows { try PiRuntime.validate(executable: "/nonexistent/" + UUID().uuidString) }
    }
    func testDeliverablesRequireRealFilesAndRespectWorkspaceBoundary() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("plaude-artifact-check-" + UUID().uuidString)
        let root = base.appendingPathComponent("workspace")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let document = root.appendingPathComponent("my report.md"), outside = base.appendingPathComponent("private.txt")
        try "# Real document".write(to: document, atomically: true, encoding: .utf8)
        try "Outside workspace".write(to: outside, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("escape.txt"), withDestinationURL: outside)
        let items: [TranscriptItem] = [
            .init(kind: .tool, title: "write_file: my report.md", status: "completed", input: .object(["path": .string("my report.md")])),
            .init(kind: .tool, title: "write_file: missing.pdf", status: "completed", input: .object(["path": .string("missing.pdf")])),
            .init(kind: .assistant, text: "[report](\(document.absoluteString)) [escape](escape.txt) [remote](https://example.com/a.pdf) [missing](missing.pdf)"),
            .init(kind: .tool, title: "write_file: failed.md", status: "failed", input: .object(["path": .string("failed.md")]))
        ]
        expectEqual(LocalArtifact.discover(in: items, workspace: root.path).map(\.url), [document])
        let delivery="交付 [报告](<\(document.path)>)，还有 [网页](https://example.com/a.pdf)。"
        expectEqual(LocalArtifact.fileLinks(in:delivery).map(\.destination),[document.path])
        expectEqual(LocalArtifact.compactFileLinks(in:delivery),"交付 报告，还有 [网页](https://example.com/a.pdf)。")
        expectEqual(LocalArtifact.compactFileLinks(in:"交付 [报告]("+root.path+"/尚未输出完"),"交付 报告")
        expectEqual(ClawdReplyStream.bubbleText("交付 [报告]("+root.path+"/尚未输出完"),"交付 报告")
        expectEqual(LocalArtifact.compactFileLinks(in:"[\(document.path)](\(document.absoluteString))"),document.lastPathComponent)
        var transcript = Transcript(); transcript.user("Review", content: [.object(["type": .string("resource_link"), "uri": .string(document.absoluteString)])])
        expectEqual(transcript.items[0].content.count, 1)
        expectEqual(LocalArtifact.discover(in: transcript.items, workspace: root.path).count, 0, "Input attachments must not be delivered as generated files")
    }
    func testReusedWireIDsDoNotRewriteEarlierNodes() {
        var transcript = Transcript(); transcript.user("first")
        func chunk(_ text: String, thought: Bool = false) -> JSON {
            .object(["sessionUpdate": .string(thought ? "agent_thought_chunk" : "agent_message_chunk"), "messageId": .string("provider-turn-id"), "content": .object(["type": .string("text"), "text": .string(text)])])
        }
        transcript.apply(chunk("first thought", thought: true))
        transcript.apply(chunk("prelude"))
        transcript.apply(.object(["sessionUpdate": .string("tool_call"), "toolCallId": .string("tool"), "title": .string("read_file"), "status": .string("completed")]))
        transcript.apply(chunk("second thought", thought: true))
        transcript.apply(chunk("answer")); transcript.apply(chunk(" continued"))
        transcript.endTurn(); transcript.user("next"); transcript.apply(chunk("new turn"))
        expectEqual(transcript.items.filter { $0.kind == .thought }.map(\.text), ["first thought", "second thought"])
        expectEqual(transcript.items.filter { $0.kind == .assistant }.map(\.text), ["prelude", "answer continued", "new turn"])
        expectEqual(Set(transcript.items.map(\.id)).count, transcript.items.count)
    }
    func testChronologicalSegmentsNeverMoveRenderedProse() {
        let prelude = TranscriptItem(id: "prelude", kind: .assistant, text: "I will inspect it.")
        var turn = ConversationTurn.group([prelude])[0]
        let before = turn.segments[0]
        turn.items.append(.init(id: "tool", kind: .tool, title: "read_file", status: "in_progress"))
        expectEqual(turn.segments[0], before)
        turn.items.append(.init(id: "thought", kind: .thought, text: "Now I understand."))
        expectEqual(turn.segments[0], before)
        expectEqual(turn.segments[1].id, "tool")
        turn.items.append(.init(id: "answer", kind: .assistant, text: "The result."))
        expectEqual(turn.segments.map(\.id), ["prelude", "tool", "answer"])
        expectEqual(turn.segments.flatMap(\.items), turn.items)
    }
    func testThoughtDurationsUseLiveBoundariesOnly() {
        func chunk(_ kind: String, _ text: String) -> JSON {
            .object(["sessionUpdate": .string(kind), "content": .object(["type": .string("text"), "text": .string(text)])])
        }
        let start = Date(timeIntervalSince1970: 100), end = start.addingTimeInterval(8)
        var live = Transcript()
        live.apply(chunk("agent_thought_chunk", "first"), observedAt: start)
        live.apply(chunk("agent_thought_chunk", " second"), observedAt: start.addingTimeInterval(3))
        expectEqual(live.items.count, 1); expectEqual(live.items[0].timestamp, start)
        expectEqual(live.items[0].thoughtEndedAt, nil)
        live.apply(chunk("agent_message_chunk", "answer"), observedAt: end)
        expectEqual(live.items[0].thoughtEndedAt, end)
        expectEqual(live.items[1].timestamp, end)
        live.endTurn(at: end.addingTimeInterval(5))
        expectEqual(live.items[0].thoughtEndedAt, end)
        var replay = Transcript()
        replay.apply(chunk("agent_thought_chunk", "history")); replay.endTurn(at: end)
        expectEqual(replay.items[0].timestamp, nil); expectEqual(replay.items[0].thoughtEndedAt, nil)
    }
    func testMissingWorkspaceFallsBackBeforeSessionCreate() throws {
        let missing = "/tmp/plaude-missing-workspace-" + UUID().uuidString
        precondition(!PiRuntime.isExistingDirectory(missing))
        precondition(!PiRuntime.isExistingDirectory("relative/workspace"))
        precondition(!PiRuntime.isExistingDirectory(""))
        let fallback = PiRuntime.usableWorkspace(missing)
        precondition(PiRuntime.isExistingDirectory(fallback))
        precondition(fallback != missing)
        let real = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-workspace-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: real) }
        expectEqual(PiRuntime.usableWorkspace(real.path), real.path)
        let file = real.appendingPathComponent("not-a-directory")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        expectEqual(PiRuntime.usableWorkspace(file.path), fallback)
        let raw = """
        Internal error
        {
          "details" : "invalid_params"
        }
        """
        let explained = PiRuntime.sessionStartFailure(raw, workspace: missing)
        precondition(explained?.contains(missing) == true)
        precondition(explained?.contains("不存在") == true)
        expectEqual(PiRuntime.sessionStartFailure("provider timeout", workspace: real.path), nil)
        print("PASS: missing workspace falls back before session.create")
    }
    func testModelResolutionRPCFailure() {
        let raw = "Internal error\n{\"details\":\"model_resolution_failed\"}"
        let failure = RPCError(raw, data: .object(["details": .string("model_resolution_failed")]))
        precondition(failure.isModelResolutionFailure)
        expectEqual(failure.localizedDescription, RPCError.modelResolutionMessage)
        expectEqual(failure.message, raw)
        let typed = RPCError("Provider selection refused", data: .object(["code": .string("model_resolution_failed")]))
        expectEqual(typed.localizedDescription, RPCError.modelResolutionMessage)
        let unrelated = RPCError(raw, data: .object(["details": .string("invalid_params")]))
        precondition(!unrelated.isModelResolutionFailure)
        expectEqual(unrelated.localizedDescription, raw)
    }
    func testPiProviderFailureIsActionableAndPrivate() {
        var transcript = PiTranscript()
        let secret = "provider-field-must-not-reach-the-UI"
        _ = transcript.consume(.object(["type": .string("message_end"), "message": .object([
            "role": .string("assistant"), "stopReason": .string("error"),
            "errorMessage": .string("402: Insufficient Balance (" + secret + ")")
        ])]))
        expectEqual(transcript.promptFailure?.data["code"].string, "provider_balance")
        precondition(transcript.promptFailure?.localizedDescription.contains("余额") == true)
        precondition(transcript.promptFailure?.localizedDescription.contains(secret) == false)
        _ = transcript.consume(.object(["type": .string("message_start"), "message": .object(["role": .string("assistant")])]))
        precondition(transcript.promptFailure == nil)
        expectEqual(RPCError.piPromptFailure("401: API key invalid").data["code"].string, "provider_auth")
        expectEqual(RPCError.piPromptFailure("429 Too Many Requests").data["code"].string, "provider_rate_limited")
        expectEqual(RPCError.piPromptFailure("503: busy").data["code"].string, "provider_unavailable")
        expectEqual(RPCError.piPromptFailure("Unexpected " + secret).data["code"].string, "pi_prompt_failed")
    }
    func testWorkingMarkSeamsAndRemountContinuity() {
        let counts = ["thinkingFast": 28, "toolCall1": 70, "toolCall2": 52, "toolCall3": 61, "sparkToNodes": 16, "nodes3": 158, "nodes4": 158]
        let timings = counts.mapValues { TurnMarkPlayback.Timing(frameCount: $0, speed: 33) }
        for milliseconds in stride(from: 0, through: 12_000, by: 19) {
            var playback = TurnMarkPlayback(timings: timings, at: 0)
            let handoff = Double(milliseconds) / 1000
            playback.setMode(.nodes, at: handoff)
            for delay in [0.0, 0.032, 0.6, 1.0, 5.0, 60.0] {
                guard let frame = playback.frame(at: handoff + delay), let count = counts[frame.sheet] else { preconditionFailure("Missing sprite frame") }
                precondition(frame.index >= 0 && frame.index < count)
            }
            let before = playback.frame(at: handoff + 2)
            playback.setMode(.nodes, at: handoff + 2) // A new view host must not restart the shared clock.
            expectEqual(playback.frame(at: handoff + 2), before)
            playback.setMode(.settled, at: handoff + 3)
            expectEqual(playback.frame(at: handoff + 4), nil)
        }
    }
    func testSessionWorkspaceOrderAndRemoval() {
        expectEqual(SessionProjectPath.canonical("/var"), SessionProjectPath.canonical("/private/var"))
        var state = SessionWorkspace(members:["a","b","a","","c"])
        expectEqual(state.members,["a","b","c"])
        state.open("b");state.open("d")
        expectEqual(state.members,["a","b","c","d"])
        expectEqual(state.neighbor(removing:"d"),"c")
        expectEqual(state.neighbor(removing:"a"),"b")
        state.move("d",before:"b")
        expectEqual(state.members,["a","d","b","c"])
        state.move("a",to:3)
        expectEqual(state.members,["d","b","c","a"])
        state.remove("a");state.remove("d");state.remove("b")
        expectEqual(state.neighbor(removing:"c"),nil)
        expectEqual(state.members,["c"])
    }

}
