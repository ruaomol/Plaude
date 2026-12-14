import Foundation
@testable import PiriAssistant

/// Isolated CLI smoke test. The only provider is a loopback event fixture.
@main enum Integration {
    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        precondition(FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == root.path)
        let cli = URL(fileURLWithPath: CommandLine.arguments[2])
        let memory = PlaudeMemory()
        memory.load(directory: root.appending(path: "memory"))
        let runtime = PiRuntime()
        defer { runtime.close() }
        var callbacks = 0
        runtime.onTool = { name, args in
            precondition(name == "plaude_memory" && args["action"] as? String == "save")
            callbacks += 1
            return memory.handle(args, valid: { true })
        }
        let names = PiriToolCatalog.names(desktop: true)
        let payload = PiriToolCatalog.all.filter { names.contains($0.name) }.map {
            ["name": $0.name, "label": $0.label, "description": $0.description, "parameters": $0.parameters] as [String: Any]
        }
        let schemas = try JSONSerialization.data(withJSONObject: payload)
        let request = PiRequest(text: "请记住我喜欢燕麦拿铁", sessionKey: "fixture",
            systemPrompt: PiriPrompt.system, workingDirectory: root, mode: .personal, executable: cli,
            ephemeral: true, callTools: true, model: "fixture/assistant-test", imageRequired: false, egoBrowser: true,
            nativeToolNames: names, nativeToolSchemasJSON: String(decoding: schemas, as: UTF8.self))
        var reply = ""
        for try await event in runtime.stream(request) {
            if case .text(let part) = event { reply += part }
        }
        precondition(callbacks == 1 && memory.facts.first?.text == "燕麦拿铁" && reply.contains("记住了"))
        var invalid = request
        invalid.model = "fixture/not-an-installed-model"
        invalid.sessionKey = "missing-model"
        do {
            for try await _ in runtime.stream(invalid) {}
            preconditionFailure("Cuet sent a request after Pi substituted its default model")
        } catch {
            precondition(error.localizedDescription.contains("无法使用所选模型"), error.localizedDescription)
        }
        precondition(callbacks == 1, "An invalid selection should not have sent tools")
        let terminalRuntime = PiRuntime()
        defer { terminalRuntime.close() }
        let terminalReply = "已停止重复输入，原窗口需要核对。"
        var attempts = 0
        terminalRuntime.onTool = { name, _ in
            precondition(name == "desktop_action")
            attempts += 1
            return .init(text: "input not delivered", ok: false, completedTurnReply: terminalReply)
        }
        var blockedRequest = request
        blockedRequest.sessionKey = "terminal-failure"
        blockedRequest.text = "cuet-terminal-failure-fixture"
        var terminalAnswer = ""
        for try await event in terminalRuntime.stream(blockedRequest) {
            if case .text(let part) = event { terminalAnswer += part }
        }
        precondition(attempts == 1 && terminalAnswer == terminalReply, "A failed final receipt must end the Pi turn")
        print("PASS an explicitly terminal receipt ends Pi without another tool round")
        let clickRuntime = PiRuntime()
        defer { clickRuntime.close() }
        var clickCalls = 0, clicks = CuetActionEvidence()
        clickRuntime.onTool = { name, args in
            precondition(name == "desktop_action" && args["x"] as? Int == 40)
            clickCalls += 1
            let reply = clicks.settle(kind: "click", request: "点击确认", receipt: .verified)
            return .init(text: "verified", completedTurnReply: reply, evidence: .verified)
        }
        var single = request
        single.sessionKey = "cuet-one-click"
        single.text = "cuet-one-click"
        var clickAnswer = "", successes = 0
        for try await event in clickRuntime.stream(single) {
            if case .text(let text) = event { clickAnswer += text }
            if case .toolFinished(_, let id, let ok, _, let evidence) = event {
                if evidence == .withheld { continue }
                precondition(id == "click_0" && ok && evidence == .verified, "unexpected click result: \(id) \(ok) \(String(describing: evidence))")
                successes += 1
            }
        }
        precondition(clickCalls == 1 && successes == 1 && clickAnswer == clicks.stopped)
        print("PASS Pi batch with three different coordinates delivered exactly one verified click")
        let recoveryRuntime = PiRuntime()
        defer { recoveryRuntime.close() }
        var recoveryCalls: [String] = []
        recoveryRuntime.onTool = { name, args in
            recoveryCalls.append(name)
            switch recoveryCalls.count {
            case 1:
                precondition(name == "desktop_action" && args["text"] as? String == "fixture")
                return .init(text: "confirmed not sent", ok: false)
            case 2:
                precondition(name == "desktop_observe")
                return .init(text: "original window is fresh", desktopFrameChange: .replaced)
            case 3:
                precondition(name == "desktop_action" && args["text"] as? String == "fixture")
                return .init(text: "same text delivered")
            default: preconditionFailure("unexpected recovery step")
            }
        }
        var retryRequest = request
        retryRequest.sessionKey = "desktop-recovery"
        retryRequest.text = "cuet-desktop-recovery-fixture"
        var recovered = ""
        for try await event in recoveryRuntime.stream(retryRequest) {
            if case .text(let part) = event { recovered += part }
        }
        precondition(recoveryCalls == ["desktop_action", "desktop_observe", "desktop_action"] &&
                     recovered.contains("恢复成功"))
        print("PASS Pi recovered after confirmed non-delivery and reissued the identical input after refreshing")
        PlaudePiLaunch.current.withLock { $0 = .init(executable: cli.path, directory: root) }
        let settings = PiriSettings.shared
        settings.backend = .pi
        settings.piModel = "fixture:assistant-test"
        settings.desktopControl = true
        settings.playSounds = false
        let cuet = PiriController(settings: settings)
        cuet.shortcutPhrases = .init(directory: root.appending(path: "phrases"))
        var channel = "one"
        cuet.channelOrigin = { _ in CuetOrigin(channel: channel, profile: "test") }
        func ask(_ question: String, expecting: String) async throws {
            cuet.switchToTyping()
            cuet.updateTypedDraft(question)
            cuet.submitTyped()
            let deadline = Date().addingTimeInterval(12)
            while cuet.phase.isWorking && Date() < deadline { try await Task.sleep(for: .milliseconds(35)) }
            precondition(cuet.phase == .idle && cuet.response.contains(expecting),
                         "\(question) → \(cuet.phase), \(cuet.response)")
        }
        try await ask("以后我说早读就翻译今天的标题", expecting: "已学会")
        precondition(cuet.phraseReceipt?.phrase == "早读")
        try await ask("早读。", expecting: "翻译结果")
        channel = "two"
        cuet.refreshRegionReferenceScope()
        try await ask("早读", expecting: "其他频道")
        cuet.dismiss()
        print("PASS Cuet → real Pi tool loop → phrase creation and scoped replay")
        print("PASS Pi RPC → extension → local memory → tool result → streamed answer, and missing selections fail closed")
    }
}
