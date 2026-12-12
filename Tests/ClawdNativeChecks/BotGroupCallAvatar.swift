import AppKit
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class GroupAvatarMic: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}
@MainActor private final class GroupAvatarOutput: BotVoiceOutput {
    var onSpeaking: ((Bool, String) -> Void)?, onLevel: ((Float) -> Void)?, onError: ((String) -> Void)?
    func enqueue(_ text: String, speaker: String) { onSpeaking?(true, speaker) }
    func stop() { onSpeaking?(false, "") }
    func setMuted(_ muted: Bool) { if muted { stop() } }
}

/// Production native controller, bridge and WebKit avatar components; the
/// microphone/output/native lane are isolated fixtures. No model is called.
@main struct BotGroupCallAvatarChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("plaude-group-call-avatar-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let evidence = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Artifacts/bot-presentation-refinement-20261118/group-call")
        try fm.createDirectory(at: evidence, withIntermediateDirectories: true)
        let suite = "plaude.group-call-avatar." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: folder) }
        var modelRequests = 0
        let transport = ClawdSessionTransport(request: { method, fields, _ in
            if method == "_plaude/bot_voice" { return .object(["sessionId": .string("foreground-avatar")]) }
            if method == "session/load" { return .object([:]) }
            modelRequests += 1; throw RPCError("Unexpected native request: " + method)
        }, notify: { _, _ in }, bridge: { _, _, _ in .object([:]) })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"), companionTransport: transport)
        defer { store.shutdown() }
        let ids = ["bot-a", "bot-b", "bot-c", "bot-d", "bot-e"]
        let shapes = ["blob", "square", "heart", "flower", "triangle"]
        let colors = ["clay", "sage", "blue", "rose", "violet"]
        let bots: [JSON] = ids.enumerated().map { index, id in
            .object(["id": .string(id), "name": .string("Member " + id), "sessionID": .string("canonical-" + id),
                "workspace": .string(folder.path), "revision": .string("r1"), "avatarShape": .string(shapes[index]), "avatarColor": .string(colors[index])])
        }
        store.botTransport = { _ in .object(["bots": .array(bots), "rooms": .array([
            .object(["id": .string("room-avatar"), "name": .string("打招呼"), "leadID": .string(ids[0]), "memberIDs": .array(ids.map(JSON.string)), "revision": .string("r1")])
        ]), "activity": .array([]), "tasks": .array([]), "links": .array([])]) }
        store.isConnected = true; store.mode = .bot; store.page = .conversation
        await store.refreshBotTeam(); store.openBotRoom("room-avatar")
        let output = GroupAvatarOutput(), microphone = GroupAvatarMic()
        let voice = VoiceInput(requestMicrophone: { true }, makeSession: { microphone })
        let call = BotVoiceController(store: store, target: .room(id: "room-avatar", members: ids), voice: voice, output: output)
        store.botVoice = call; call.start()
        defer { call.end() }
        let slot = NSView(frame: .init(x: 0, y: 0, width: 408, height: 300)), surface = call.surface
        surface.bind(store: store, call: call, onHeight: { _ in }); surface.attach(slot)
        let window = NSWindow(contentRect: .init(x: 24, y: 40, width: 408, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = slot; window.orderBack(nil)
        defer { surface.detach(slot); window.orderOut(nil) }
        guard let web = surface.web else { throw RPCError("Missing call WebKit") }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw RPCError(message) } }
        func wait(_ name: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<240 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(20)) }
            throw RPCError("Timeout: " + name)
        }
        func update(_ reduced: Bool = true) { surface.update(reduced: reduced, dark: false) }
        func portrait(_ kind: String) async throws -> Bool {
            (try await web.evaluateJavaScript("document.querySelector('[data-voice-avatar-kind=\"" + kind + "\"]')!==null")) as? Bool == true
        }
        func capture(_ name: String) async throws {
            let configuration = WKSnapshotConfiguration()
            configuration.rect = CGRect(x: 0, y: 0, width: web.bounds.width, height: 62)
            let image = try await web.takeSnapshot(configuration: configuration)
            if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try png.write(to: evidence.appendingPathComponent(name + ".png"))
            }
        }
        update()
        try await wait("native room ready") { call.phase == .active && call.foregroundSession == "foreground-avatar" }
        update(); try await wait("idle group avatar") { try await portrait("group") }
        try require(call.groupCall && call.avatarSpeakerID.isEmpty && call.members.count == 5, "Room defaulted to its lead portrait")
        let initial = try await web.evaluateJavaScript("(()=>{window.fixtureGroup=document.querySelector('.grok-voice-group svg');window.fixtureMember=document.querySelector('.grok-voice-member svg');return {roster:Number(fixtureGroup.dataset.rosterCount),count:Number(fixtureGroup.dataset.memberCount),memberArtOnly:Array.from(fixtureGroup.children).every(member=>!!member.dataset.memberId),title:document.querySelector('.grok-voice-avatar').title,memberInert:fixtureMember.parentElement.inert}})()") as! [String: Any]
        try require(initial["roster"] as? Int == 5 && initial["count"] as? Int == 3 && initial["memberArtOnly"] as? Bool == true
            && initial["title"] as? String == "打招呼" && initial["memberInert"] as? Bool == true,
            "Idle call did not keep a compact portrait of real members or the hidden portrait could respond to pointer input")
        try await capture("room-idle")
        // The actual speaker is resolved against the full call roster.
        output.onSpeaking?(true, "bot-e"); output.onLevel?(0.6); update()
        try await wait("fifth member speaking with decoded outfit") {
            (try await web.evaluateJavaScript("!!document.querySelector('[data-voice-avatar-kind=member][data-voice-avatar-speaker=bot-e] .grok-voice-member [data-part=hat] use[href^=\"#bot-clawd-hat-wizard.\"]')&&fixtureGroup.parentElement.inert")) as? Bool == true
        }
        let spoken = try await web.evaluateJavaScript("({id:document.querySelector('.grok-voice-portrait').dataset.voiceAvatarSpeaker,shape:document.querySelector('.grok-voice-member').dataset.botShape,sourcePalette:!document.querySelector('.grok-voice-member svg [data-part=body]>use')?.hasAttribute('filter'),hat:document.querySelector('.grok-voice-member svg [data-part=hat]>use')?.getAttribute('href'),title:document.querySelector('.grok-voice-avatar').title,retained:window.fixtureMember===document.querySelector('.grok-voice-member svg')})") as! [String: Any]
        try require(call.avatarSpeakerID == "bot-e" && spoken["id"] as? String == "bot-e" && spoken["shape"] as? String == "wizard"
            && spoken["sourcePalette"] as? Bool == true && (spoken["hat"] as? String)?.hasPrefix("#bot-clawd-hat-wizard.") == true && spoken["title"] as? String == "Member bot-e"
            && spoken["retained"] as? Bool == true, "PCM speaker did not drive the original member figure")
        try await capture("room-speaking")
        output.stop(); update(); try await wait("drained room portrait") { try await portrait("group") }
        try require(call.speakerID == "bot-e" && call.avatarSpeakerID.isEmpty, "Last speaker leaked into the idle room head")
        // Measure the real CSS handoff, then reverse before it finishes. Keep
        // this owned test window visible for RAF; never activate or make key.
        window.orderFrontRegardless(); update(false)
        try await wait("motion enabled") { (try await web.evaluateJavaScript("document.documentElement.dataset.reduced==='false'")) as? Bool == true }
        _ = try await web.takeSnapshot(configuration: nil)
        _ = try await web.evaluateJavaScript("""
        (()=>{window.fixtureAvatarFrames=[];window.fixtureSampling=true;const sample=()=>{
          const group=document.querySelector('.grok-voice-group'),member=document.querySelector('.grok-voice-member'),seat=document.querySelector('.grok-voice-portrait');
          fixtureAvatarFrames.push({group:Number(getComputedStyle(group).opacity),member:Number(getComputedStyle(member).opacity),kind:seat.dataset.voiceAvatarKind,speaker:seat.dataset.voiceAvatarSpeaker,retained:fixtureGroup===group.querySelector('svg')&&fixtureMember===member.querySelector('svg')});
          if(fixtureSampling&&fixtureAvatarFrames.length<120)requestAnimationFrame(sample);
        };requestAnimationFrame(sample);return true})()
        """)
        output.onSpeaking?(true, "bot-e"); update(false)
        do {
            try await wait("intermediate fifth-member crossfade") {
                (try await web.evaluateJavaScript("fixtureAvatarFrames.some(f=>f.kind==='member'&&f.speaker==='bot-e'&&f.group>.02&&f.group<.98&&f.member>.02&&f.member<.98)")) as? Bool == true
            }
        } catch {
            let state = try await web.evaluateJavaScript("""
            JSON.stringify({frames:fixtureAvatarFrames.slice(0,30),visibility:document.visibilityState,
              transition:getComputedStyle(document.querySelector('.grok-voice-member')).transitionDuration})
            """) as? String ?? ""
            throw RPCError("\(error.localizedDescription) \(state)")
        }
        output.stop(); update(false)
        try await wait("interrupted handoff restores group") {
            (try await web.evaluateJavaScript("document.querySelector('.grok-voice-portrait').dataset.voiceAvatarKind==='group'&&Number(getComputedStyle(document.querySelector('.grok-voice-group')).opacity)>.999&&Number(getComputedStyle(document.querySelector('.grok-voice-member')).opacity)<.001")) as? Bool == true
        }
        let animation = try await web.evaluateJavaScript("(()=>{fixtureSampling=false;return {frames:fixtureAvatarFrames,retained:fixtureAvatarFrames.every(f=>f.retained),fifthMember:fixtureAvatarFrames.some(f=>f.speaker==='bot-e'),returnedToGroup:fixtureAvatarFrames.at(-1)?.kind==='group'}})()") as! [String: Any]
        try require(animation["retained"] as? Bool == true && animation["fifthMember"] as? Bool == true && animation["returnedToGroup"] as? Bool == true,
            "Interrupted handoff lost its native speaker or retained figure")
        output.onSpeaking?(true, "bot-a"); update(false)
        try await wait("first audible coworker") {
            (try await web.evaluateJavaScript("document.querySelector('.grok-voice-avatar').title==='Member bot-a'")) as? Bool == true
        }
        _ = try await web.evaluateJavaScript("""
        (()=>{window.fixtureDirectHandoffs=0;
          const animate=fixtureMember.animate.bind(fixtureMember),update=window.plaudeBotVoiceUpdate;
          fixtureMember.animate=(...args)=>{fixtureDirectHandoffs++;return animate(...args)};
          window.plaudeBotVoiceUpdate=state=>{window.fixturePaused=state.paused;update(state)};
          return true})()
        """)
        output.onSpeaking?(true, "bot-b"); update(false)
        do {
            try await wait("direct member-to-member focus") {
                (try await web.evaluateJavaScript("""
                (()=>{const p=document.querySelector('.grok-voice-portrait'),svg=p.querySelector('.grok-voice-member svg');
                  return p.dataset.voiceAvatarKind==='member'&&p.dataset.voiceAvatarSpeaker==='bot-b'&&svg===fixtureMember
                  &&document.querySelector('.grok-voice-avatar').title==='Member bot-b'&&fixtureDirectHandoffs===1})()
                """)) as? Bool == true
            }
        } catch {
            let state = try await web.evaluateJavaScript("""
            JSON.stringify({paused:window.fixturePaused,direct:window.fixtureDirectHandoffs,
              speaker:document.querySelector('.grok-voice-portrait').dataset.voiceAvatarSpeaker,
              name:document.querySelector('.grok-voice-avatar').title})
            """) as? String ?? ""
            throw RPCError("\(error.localizedDescription) \(state)")
        }
        output.onSpeaking?(true, "bot-c"); update()
        try await wait("reduced motion switches immediately") {
            (try await web.evaluateJavaScript("document.querySelector('.grok-voice-avatar').title==='Member bot-c' && fixtureMember.getAnimations().length===0")) as? Bool == true
        }
        window.orderBack(nil)
        output.onSpeaking?(true, "not-a-member"); update()
        try require(call.avatarSpeakerID.isEmpty, "An unknown speaker was presented as a group member")
        try await wait("unknown speaker keeps group") {
            let group = try await portrait("group")
            let unnamed = try await web.evaluateJavaScript("document.querySelector('.grok-voice-avatar').title==='打招呼'") as? Bool == true
            return group && unnamed
        }
        output.onSpeaking?(true, "bot-b"); update(false); try await wait("member b") { try await portrait("member") }
        call.speechStarted(); update(false); try await wait("barge-in returns group") { try await portrait("group") }
        microphone.onUtterance?("")
        output.onSpeaking?(true, "bot-a"); update(false)
        call.toggleSpeaker(); update(false); try await wait("muted returns group") { try await portrait("group") }
        let retained = try await web.evaluateJavaScript("window.fixtureGroup===document.querySelector('.grok-voice-group svg')&&window.fixtureMember===document.querySelector('.grok-voice-member svg')") as? Bool == true
        try require(retained && modelRequests == 0, "Avatar handoff replaced engines or called a model")
        let report: [String: Any] = ["passed": true, "idleGroupPortrait": true, "rosterMembers": 5, "fullRosterSpeakerLookup": true,
            "speakerAppearance": spoken, "animatedHandoff": animation, "drainedRestoresGroup": true, "unknownMemberRejected": true, "bargeInRestoresGroup": true,
            "speakerMuteRestoresGroup": true, "retainedSVGEngines": retained, "activeSpeakerTooltip": true,
            "directMemberHandoff": true, "reducedMotionSwitchesImmediately": true, "modelRequests": modelRequests,
            "scope": "Production controller/native bridge/WebKit; injected microphone and output; no real model or physical audio"]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: evidence.appendingPathComponent("group-call-avatar.json"))
        print("PASS: compact call portrait, exact PCM member including fifth member, continuous handoff, drain/barge-in/mute and retained SVG; no model")
    }
}
