import AppKit
import PiKit
@testable import Plaude

@MainActor private final class ChannelMic: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    var continuous = false
    func configureForCall() { continuous = true }
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}
@MainActor private final class ChannelSpeaker: BotVoiceOutput {
    var onSpeaking: ((Bool, String) -> Void)?, onLevel: ((Float) -> Void)?, onError: ((String) -> Void)?
    var lines: [String] = []
    var isDrained = true
    func drain() { isDrained = true; onSpeaking?(false, "") }
    func enqueue(_ text: String, speaker: String) { isDrained = false; lines.append(text); onSpeaking?(true, speaker) }
    func stop() { drain() }
    func setMuted(_ muted: Bool) { if muted { stop() } }
}

@main struct NativeDuplexCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.contains("/plaude-probe-"),
              URL(fileURLWithPath: home).resolvingSymlinksInPath().path == fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path,
              !fm.fileExists(atPath: PiRuntime.sessions.path) else { throw RPCError("Isolated home required") }
        guard !PlaudeEdition.isPublic || PlaudeEdition.publicBundleIdentifier.hasPrefix("app.plaude.test.") else {
            throw RPCError("Isolated public preference domain required")
        }
        defer {
            if PlaudeEdition.isPublic {
                let id = PlaudeEdition.publicBundleIdentifier
                UserDefaults(suiteName: id)?.removePersistentDomain(forName: id)
            }
        }
        try PiRuntime.prepareDirectories()
        let args = CommandLine.arguments
        guard args.count == 3, let port = UInt16(args[1]), args[2].hasPrefix("/tmp/plaude-duplex-") else {
            throw RPCError("Run Tests/RuntimeBridge/check-duplex-app.py")
        }
        let agent = PiRuntime.home.appendingPathComponent("agent")
        try fm.createDirectory(at: agent, withIntermediateDirectories: true)
        let modelID = try PiEndpointCatalog.add(format: .chat, address: "http://127.0.0.1:\(port)/v1/chat/completions",
                                                  model: "proof", apiKey: "offline")
        try #"{"defaultProvider":"custom-127.0.0.1","defaultModel":"proof"}"#.write(to: agent.appendingPathComponent("settings.json"), atomically:true, encoding:.utf8)
        let suite = "plaude-probe-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let store = AppStore(starting:false, defaults:defaults, sessionIndexURL:PiRuntime.root.appendingPathComponent("probe.json"))
        defer { store.shutdown(); defaults.removePersistentDomain(forName:suite) }
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.clawdSounds = false; prefs.clawdCallTopics = false
        try await store.client.start(executable:PiRuntime.executable)
        store.isConnected = true
        await store.prepareModelPicker()
        guard let choice = store.models.first(where: { $0.id == modelID }) else { throw RPCError("Pi rejected the new endpoint") }
        if PlaudeEdition.isPublic {
            guard PiRuntime.publicChatSelection.isEmpty, PiRuntime.selectedPublicPi == nil,
                  PiRuntime.executable == PiRuntime.bundledPublicPi.path else { throw RPCError("Expected isolated preferences and bundled Pi") }
            await store.selectModel(choice)
            guard store.publicChatModelReady else { throw RPCError("No explicit chat model") }
        }
        await store.refreshCompanionConfiguration()
        guard await store.saveCompanionConfiguration(["foregroundModel": .string(modelID), "callModel": .string(modelID)]),
              !PlaudeEdition.isPublic || store.publicCallModelReady else { throw RPCError("No explicit call model") }
        func wait(_ name: String, _ check: () -> Bool) async throws {
            for _ in 0..<600 {
                if check() { return }
                try await Task.sleep(for:.milliseconds(20))
            }
            throw RPCError("Timeout \(name) \(store.error ?? "") \(store.botVoice?.error ?? "")")
        }
        func received(_ label: String) -> Bool { fm.fileExists(atPath:args[2]+"/"+label) }
        func prompt(_ label: String) -> String { "请读一下 fixture.txt，验证 proof-" + label }
        let mic = ChannelMic()
        let call = ClawdCallController(store: store, preferences: prefs,
            voice: VoiceInput(requestMicrophone: { true }, makeSession: { mic }), soundOutput: ClawdAudio(preferences:prefs, dryRun:true))
        call.startText()
        try await wait("call connected") { call.phase == .connected }
        call.typed = prompt("hold"); call.sendTyped()
        try await wait("native receipt") { received("hold") }
        let session = call.session
        call.enableVoice()
        try await wait("voice") { call.voice.phase == .listening }
        mic.onSpeechStart?()
        try await wait("Pi stream cancelled during speech") { received("interrupted-hold") }
        mic.onPartial?(prompt("little")); mic.onEndpoint?(); mic.onUtterance?(prompt("little"))
        try await wait("new turn") { received("little") && !call.busy }
        guard session != nil, session == call.session, call.active, store.permissions.isEmpty else { throw RPCError("Call lost") }
        mic.onSpeechStart?(); mic.onUtterance?("我要上飞机了，有空再聊。proof-endLittle")
        try await wait("Little C live receipt") { received("endLittle") && call.assistantEnding }
        try await wait("Little C farewell") { call.phase == .ended && call.endedByAssistant && !call.voice.active }
        print("PASS: Small C text to voice, real tool, early stream interruption, same-session follow-up")
        store.newConversation(.duet)
        store.draft = prompt("duetText"); await store.send()
        try await wait("Duet text") { received("duetText") }
        let duetMic = ChannelMic(), duetOutput = ChannelSpeaker()
        store.startDuetVoice(voice:VoiceInput(requestMicrophone:{ true }, makeSession:{ duetMic }), output:duetOutput)
        try await wait("Duet voice opened") { store.duetVoice?.started != nil }
        duetMic.onSpeechStart?(); duetMic.onUtterance?(prompt("holdDuet"))
        try await wait("Duet first receipt") { received("holdDuet") }
        duetMic.onSpeechStart?()
        try await wait("Duet stream cancelled") { received("interrupted-holdDuet") }
        duetMic.onUtterance?(prompt("duetVoice"))
        try await wait("Duet speech") { received("duetVoice") && !store.busy }
        guard let duet = store.duetVoice else { throw RPCError("Lost Duet call") }
        duetMic.onSpeechStart?(); duetMic.onUtterance?("再见这个词怎么翻译？继续聊。proof-quote")
        try await wait("Quoted farewell stays connected") { received("quote") && !store.busy && duet.active && !duet.ending }
        store.draft = "保留频道草稿"
        duetMic.onSpeechStart?(); duetMic.onUtterance?("今天就聊这么多，改日再叙。proof-endDuet")
        try await wait("Duet farewell") { received("endDuet") && duet.ending && !store.busy && !duetOutput.isDrained }
        duetMic.onSpeechStart?(); duetMic.onUtterance?("late")
        guard duet.active, !duet.voice.active, duetOutput.lines.joined().contains("回头聊") else { throw RPCError("Duet cut off its farewell") }
        duetOutput.drain()
        try await wait("Duet drains") { store.duetVoice == nil && store.draft == "保留频道草稿" }
        store.draft = prompt("afterDuet"); await store.send()
        try await wait("Duet text after call") { received("afterDuet") }
        print("PASS: Duet text and voice")
        store.switchMode(.bot)
        let created = try await store.client.request("_plaude/bots", params: ["action": .string("create"),
            "workspace": .string(PiRuntime.workspace.path), "name":.string("Ivy"), "model":.string(modelID)])["bot"]
        let bot = BotCoworker(created)
        try await wait("roster ready") { !store.botWorking }
        await store.refreshBotTeam()
        try await wait("created coworker available") {
            store.activeCoworkers.contains { $0.id == bot.id && $0.sessionID == bot.sessionID && !$0.creating && !$0.clearing }
        }
        await store.openBot(bot.id)
        try await wait("canonical Bot conversation") {
            store.mode == .bot && store.sessionID == bot.sessionID && store.page == .conversation &&
            store.activeBot?.id == bot.id && !store.busy
        }
        store.draft = prompt("botText"); await store.send()
        try await wait("Bot text") { received("botText") }
        let botMic = ChannelMic(), botOutput = ChannelSpeaker()
        let botCall = BotVoiceController(store:store,target:.coworker(id:bot.id, session:bot.sessionID),
            voice:VoiceInput(requestMicrophone:{true}, makeSession:{botMic}),output:botOutput)
        store.botVoice = botCall; botCall.start()
        try await wait("Bot connected") { botCall.foregroundSession != nil && botCall.phase == .active }
        botMic.onSpeechStart?(); botMic.onUtterance?(prompt("holdBot"))
        try await wait("Bot first receipt") { received("holdBot") }
        botMic.onSpeechStart?()
        try await wait("Bot stream cancelled") { received("interrupted-holdBot") }
        botMic.onUtterance?(prompt("botVoice"))
        try await wait("Bot speech") { botCall.refresh(); return received("botVoice") && botCall.caption.contains("receipt-botVoice") }
        botMic.onSpeechStart?(); botMic.onUtterance?("我得去开会了，咱们晚点再聊。proof-endBot")
        try await wait("Bot farewell") { received("endBot") && botCall.ending && !botOutput.isDrained && botCall.caption.contains("回头聊") }
        botMic.onSpeechStart?(); botMic.onUtterance?("late")
        guard botCall.active, !botCall.voice.active else { throw RPCError("Bot cut off its farewell") }
        botOutput.drain()
        try await wait("Bot drains") { !botCall.active }
        print("PASS: Little C, Duet and Bot live Pi hangup, quotation, microphone lock, final audio drain and Duet text isolation")
        guard store.permissions.isEmpty && store.questions.isEmpty else { throw RPCError("Unexpected dialog") }
        print("PASS: canonical Bot text and dedicated voice session")
    }
}
