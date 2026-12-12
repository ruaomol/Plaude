import Foundation
import PiKit

extension ProtocolChecks {
    func testAntigravityTranscriptUpdates() throws {
        var transcript = Transcript()
        transcript.user("Inspect the workspace")
        let started = Date(timeIntervalSince1970: 1_700_000_000)
        let updates = [
            #"{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"I can check the source."}}"#,
            #"{"sessionUpdate":"plan","entries":[{"content":"Read the source","priority":"high","status":"in_progress"}]}"#,
            #"{"sessionUpdate":"tool_call","toolCallId":"skill","name":"read_file","kind":"read","title":"Read layout guide","locations":[{"path":"/workspace/.agents/skills/layout-audit/SKILL.md"}]}"#,
            #"{"sessionUpdate":"tool_call_update","toolCallId":"skill","status":"completed"}"#,
            #"{"sessionUpdate":"tool_call","toolCallId":"command","name":"run_command","kind":"execute","title":"Verify workspace","rawInput":{"CommandLine":"swift build","WorkingDirectory":"/workspace","Description":"Compile the changed target"}}"#,
            #"{"sessionUpdate":"tool_call_update","toolCallId":"command","status":"failed","rawOutput":{"combined_output":"\u001b[32mChecking\u001b[0m\nBuild failed","exit_code":1,"durationMs":159.5}}"#,
            #"{"sessionUpdate":"plan","entries":[{"content":"Read the source","priority":"high","status":"completed"}]}"#,
            #"{"sessionUpdate":"tool_call","toolCallId":"read","name":"view_file","kind":"read","title":"Analyze workspace configuration","rawInput":{"AbsolutePath":"/workspace/config.json","StartLine":2,"EndLine":4},"locations":[{"path":"/workspace/config.json","line":2},{"path":"/workspace/another.json"}]}"#,
            #"{"sessionUpdate":"tool_call_update","toolCallId":"read","status":"completed"}"#,
            #"{"sessionUpdate":"tool_call","toolCallId":"edit","kind":"edit","title":"Update configuration","rawInput":{"TargetFile":"/workspace/config.json","StartLine":3,"EndLine":8},"content":[{"type":"diff","path":"/workspace/config.json","oldText":"a\nb\nc\n","newText":"a\nb2\nc\nz\n"},{"type":"diff","path":"/workspace/generated.md","oldText":null,"newText":"ready\n"}]}"#,
            #"{"sessionUpdate":"tool_call_update","toolCallId":"edit","status":"completed","endedAtMs":1700000011200,"content":[{"type":"content","content":{"type":"text","text":"Edit completed"}}]}"#,
            #"{"sessionUpdate":"tool_call","toolCallId":"pending","kind":"edit","title":"Review next file","locations":[{"path":"/workspace/unmodified.json"}]}"#
        ]
        for (offset, value) in updates.enumerated() {
            let update = try JSONDecoder().decode(JSON.self, from: Data(value.utf8))
            transcript.applyAntigravity(update, observedAt: started.addingTimeInterval(Double(offset)))
        }
        transcript.finishAntigravityTurn(toolStatus: "cancelled")
        expectEqual(transcript.items.map(\.kind), [.user, .thought, .tool, .tool, .tool, .tool, .tool, .tool])
        expectEqual(transcript.items[1].thoughtEndedAt, started.addingTimeInterval(1))
        expectEqual(transcript.items[2].codePlan?.first?["status"].string, "completed")
        let skill = transcript.items[3]
        expectEqual(skill.antigravityTool?.skillName(path: skill.toolFilePath, input: skill.input), "layout-audit")
        expectEqual(skill.antigravityTool?.name, "read_file")
        expectEqual(skill.title, "Read layout guide")
        let command = transcript.items[4]
        expectEqual(command.antigravityTool?.kind, "execute")
        expectEqual(command.antigravityTool?.name, "run_command")
        expectEqual(command.antigravityTool?.command, "swift build")
        expectEqual(command.antigravityTool?.cwd, "/workspace")
        expectEqual(command.antigravityTool?.description, "Compile the changed target")
        expectEqual(command.antigravityTool?.exitCode, 1)
        expectEqual(command.antigravityTool?.durationMs, 159.5)
        expectEqual(command.antigravityTool?.endedAt, started.addingTimeInterval(5))
        expectEqual(command.status, "failed")
        expectEqual(TerminalOutputPresentation.withoutControlSequences(command.antigravityTool?.output ?? ""), "Checking\nBuild failed")
        let read = transcript.items[5]
        expectEqual(read.antigravityTool?.locations?.map(\.path), ["/workspace/config.json", "/workspace/another.json"])
        expectEqual(read.antigravityTool?.locations?.first?.line, 2)
        expectEqual(read.antigravityTool?.locations?.first?.endLine, 4)
        expectEqual(read.antigravityTool?.durationMs, nil)
        let edit = transcript.items[6]
        expectEqual(edit.toolFilePath, "/workspace/config.json")
        expectEqual(edit.status, "completed")
        expectEqual(edit.antigravityTool?.endedAt, started.addingTimeInterval(11.2))
        expectEqual(edit.antigravityTool?.locations?.first?.line, nil)
        expectEqual(edit.antigravityTool?.locations?.first?.endLine, nil)
        expectEqual(edit.antigravityTool?.diffs?.map(\.path), ["/workspace/config.json", "/workspace/generated.md"])
        expectEqual(edit.antigravityTool?.diffStats?.added, 3)
        expectEqual(edit.antigravityTool?.diffStats?.removed, 1)
        expectEqual(edit.antigravityTool?.diffPreview?.contains(" a\n-b\n+b2\n c\n+z"), true)
        expectEqual(transcript.items[7].status, "cancelled")
        expectEqual(transcript.items[7].antigravityTool?.endedAt, nil)
        transcript.user("Continue")
        transcript.applyAntigravity(.object(["sessionUpdate": .string("plan"), "entries": .array([])]))
        expectEqual(transcript.items.filter { $0.codePlan != nil }.count, 1)

        var restored = Transcript()
        for text in [updates[0], updates[7], updates[8],
                     #"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Final reply"}}"#] {
            restored.applyAntigravity(try JSONDecoder().decode(JSON.self, from: Data(text.utf8)))
        }
        expectEqual(restored.items.map(\.kind), [.thought, .tool, .assistant])
        expectEqual(restored.items[0].thoughtEndedAt, nil)
        expectEqual(restored.items[1].timestamp, nil)
        expectEqual(restored.items[1].antigravityTool?.endedAt, nil)
    }

    func testAntigravityPermissionTransport() async throws {
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-ag-permission-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let fixture = workspace.appendingPathComponent("agy")
        try Self.antigravityPermissionFixture.write(to: fixture, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path)
        let geminiDirectory = workspace.appendingPathComponent("gemini", isDirectory: true)
        let configured = ProcessInfo.processInfo.environment["PLAUDE_ANTIGRAVITY_APP_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let appDirectory = geminiDirectory.appendingPathComponent(configured.isEmpty ? "antigravity" : configured, isDirectory: true)
        try FileManager.default.createDirectory(at: appDirectory, withIntermediateDirectories: true)
        let baseSettings = appDirectory.appendingPathComponent("settings.json")
        let baseSettingsData = Data(#"{"permissions":{"allow":["Read(fixture.txt)"],"deny":["Shell(fixture-blocked)"]},"toolPermission":"request-review","enableTerminalSandbox":false,"allowNonWorkspaceAccess":false}"#.utf8)
        try baseSettingsData.write(to: baseSettings)
        let basePermissions = try JSONDecoder().decode(JSON.self, from: baseSettingsData)["permissions"]
        let manager = AntigravityACPManager(executable: fixture, geminiDirectory: geminiDirectory)
        let key = AntigravityACPKey(profileID: "test", botID: "code-session", workspace: workspace.path)

        func prompt(_ text: String, key: AntigravityACPKey, policy: String = "on-request",
                    preset: AntigravityPermissionPreset? = nil) -> (Task<AntigravityACPResult, Error>, AsyncStream<AntigravityACPEvent>) {
            let events = AsyncStream<AntigravityACPEvent>.makeStream()
            let turn = Task {
                defer { events.continuation.finish() }
                return try await manager.prompt(key: key, text: text, approvalPolicy: policy,
                                                presentPermissions: true, permissionPreset: preset) { event in
                    events.continuation.yield(event)
                }
            }
            return (turn, events.stream)
        }

        let (firstTurn, firstEvents) = prompt("allow", key: key)
        var firstIterator = firstEvents.makeAsyncIterator()
        guard let first = await firstIterator.next(), let firstGeneration = first.permissionGeneration else {
            throw RPCError("An interactive turn must wait for a decision")
        }
        expectEqual(first.requestID, .string("permission:opaque-rpc"))
        do {
            try await manager.respondToPermission(key: key, rpcID: first.requestID, generation: firstGeneration, optionID: "invented-option")
            preconditionFailure("Unknown options must not answer the original RPC")
        } catch is RPCError {}
        try await manager.respondToPermission(key: key, rpcID: first.requestID, generation: firstGeneration, optionID: "allow/project:opaque")
        let allowed = try await firstTurn.value
        expectEqual(allowed.response["stopReason"].string, "end_turn")

        let (nextTurn, nextEvents) = prompt("stop", key: key)
        var nextIterator = nextEvents.makeAsyncIterator()
        guard let next = await nextIterator.next(), let nextGeneration = next.permissionGeneration else {
            throw RPCError("The second turn must request a fresh decision")
        }
        expectEqual(next.requestID, first.requestID)
        precondition(nextGeneration != firstGeneration)
        do {
            try await manager.respondToPermission(key: key, rpcID: next.requestID, generation: firstGeneration, optionID: "allow/project:opaque")
            preconditionFailure("An old generation must not select an option for a reused RPC ID")
        } catch is RPCError {}
        await manager.cancel(key: key)
        let stopped = try await nextTurn.value
        expectEqual(stopped.response["stopReason"].string, "cancelled")

        let (declinedTurn, declinedEvents) = prompt("deny", key: key, policy: "never")
        _ = try await declinedTurn.value
        var declinedIterator = declinedEvents.makeAsyncIterator()
        let unexpected = await declinedIterator.next()
        expectEqual(unexpected?.permissionGeneration, nil)
        await manager.close(key: key)

        func project(_ name: String) throws -> AntigravityACPKey {
            let path = workspace.appendingPathComponent(name).path
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
            return AntigravityACPKey(profileID: key.profileID, botID: key.botID, workspace: path)
        }

        func recorded(_ key: AntigravityACPKey) throws -> [JSON] {
            let file = URL(fileURLWithPath: key.workspace).appendingPathComponent("acp-record.jsonl")
            let source = try String(contentsOf: file, encoding: .utf8)
            return try source.split(separator: "\n").map { try JSONDecoder().decode(JSON.self, from: Data($0.utf8)) }
        }

        func approve(_ key: AntigravityACPKey, preset: AntigravityPermissionPreset) async throws -> AntigravityACPResult {
            let (turn, events) = prompt("allow", key: key, preset: preset)
            var iterator = events.makeAsyncIterator()
            guard let event = await iterator.next(), let generation = event.permissionGeneration else {
                _ = try await turn.value
                throw RPCError("The preset answered a native request before its explicit selection")
            }
            expectEqual(event.requestID, .string("permission:opaque-rpc"))
            try await manager.respondToPermission(key: key, rpcID: event.requestID, generation: generation,
                                                  optionID: "allow/project:opaque")
            return try await turn.value
        }

        let modern = try project("preset-modern")
        let presets: [AntigravityPermissionPreset] = [.requestReview, .standard, .auto, .turbo]
        var session: String?
        for preset in presets {
            let setup = try await manager.sessionSetup(key: modern, restoring: session, permissionPreset: preset)
            expectEqual(AntigravityPermissionPreset.supportsAuto(setup), true)
            let turn = try await approve(modern, preset: preset)
            if let session { expectEqual(turn.sessionID, session) }
            session = turn.sessionID
        }
        let repeated = try await approve(modern, preset: .turbo)
        expectEqual(repeated.sessionID, session)
        await manager.close(key: modern)

        let modernRecords = try recorded(modern)
        let launches = modernRecords.filter { $0["event"].string == "start" }
        expectEqual(launches.count, presets.count)
        let expectedSettings = [("request-review", false, false), ("proceed-in-sandbox", true, false),
                                ("proceed-in-sandbox", true, false), ("always-proceed", false, true)]
        for (launch, (toolPermission, sandboxed, nonWorkspaceAccess)) in zip(launches, expectedSettings) {
            let arguments = launch["argv"].array.map(\.string)
            expectEqual(arguments.first, "acp")
            expectEqual(launch["geminiDirectory"].string, geminiDirectory.path)
            precondition(launch["cliDirectory"].string.hasPrefix("plaude-acp-"))
            let sandboxFlags = arguments.filter { $0 == "--sandbox" || $0.hasPrefix("--sandbox=") }
            expectEqual(sandboxFlags, [sandboxed ? "--sandbox" : "--sandbox=false"])
            let settings = launch["settings"]
            expectEqual(settings["toolPermission"].string, toolPermission)
            expectEqual(settings["enableTerminalSandbox"], .bool(sandboxed))
            expectEqual(settings["allowNonWorkspaceAccess"], .bool(nonWorkspaceAccess))
            expectEqual(settings["permissions"], basePermissions)
        }
        expectEqual(Set(launches.map { $0["cliDirectory"].string }).count, presets.count)
        expectEqual(try Data(contentsOf: baseSettings), baseSettingsData)
        expectEqual(modernRecords.filter { $0["method"].string == "session/new" }.count, 1)
        let loads = modernRecords.filter { $0["method"].string == "session/load" }
        expectEqual(loads.count, 3)
        precondition(loads.allSatisfy { $0["params"]["sessionId"].string == session })
        let modernModes = modernRecords.filter { $0["method"].string == "session/set_config_option" && $0["params"]["configId"].string == "mode" }
        expectEqual(modernModes.map { $0["params"]["value"].string }, ["default", "auto", "default"])
        precondition(!modernRecords.contains { $0["method"].string == "session/set_mode" })
        let nativeReplies = modernRecords.filter { $0["id"].string == "permission:opaque-rpc" }
        expectEqual(nativeReplies.count, 5)
        precondition(nativeReplies.allSatisfy { $0["result"]["outcome"]["optionId"].string == "allow/project:opaque" })

        let legacy = try project("preset-legacy")
        _ = try await manager.sessionSetup(key: legacy, permissionPreset: .auto)
        _ = try await manager.setConfigOption(key: legacy, id: "model", value: "fixture-model")
        _ = try await approve(legacy, preset: .auto)
        await manager.close(key: legacy)
        let legacyRecords = try recorded(legacy)
        let legacyMode = legacyRecords.first { $0["method"].string == "session/set_mode" }
        expectEqual(legacyMode?["params"]["modeId"].string, "auto")
        precondition(!legacyRecords.contains { $0["params"]["configId"].string == "mode" })

        let unsupported = try project("preset-unsupported")
        let setup = try await manager.sessionSetup(key: unsupported, permissionPreset: .auto)
        expectEqual(AntigravityPermissionPreset.supportsAuto(setup), false)
        do {
            _ = try await manager.prompt(key: unsupported, text: "deny", approvalPolicy: "never", permissionPreset: .auto)
            preconditionFailure("An unadvertised Auto mode must not send a prompt")
        } catch is RPCError {}
        await manager.close(key: unsupported)
        let unsupportedRecords = try recorded(unsupported)
        precondition(unsupportedRecords.allSatisfy { $0["method"].string != "session/prompt" })
    }

    private static let antigravityPermissionFixture = #"""
    #!/usr/bin/python3
    import json
    from pathlib import Path
    import sys

    def send(**fields):
        print(json.dumps(dict(jsonrpc="2.0", **fields)), flush=True)

    def record(value):
        with open("acp-record.jsonl", "a", encoding="utf-8") as log:
            log.write(json.dumps(value) + "\n")

    flavor = Path.cwd().name
    state = Path("native-mode")
    supported_modes = ["default"] if flavor == "preset-unsupported" else ["default", "auto"]
    mode = state.read_text() if state.exists() else "auto" if flavor == "preset-modern" else "default"

    def config_options():
        return [dict(id="mode", type="select", category="mode", name="Mode", currentValue=mode,
                     options=[dict(value=value, name=value) for value in supported_modes])]

    def setup():
        if flavor == "preset-modern":
            return dict(configOptions=config_options())
        if flavor in ("preset-legacy", "preset-unsupported"):
            return dict(modes=dict(currentModeId=mode, availableModes=[dict(id=value, name=value) for value in supported_modes]))
        return {}

    argv = sys.argv[1:]
    gemini_directory = Path(argv[argv.index("--gemini-dir") + 1])
    launch = dict(event="start", argv=argv, geminiDirectory=str(gemini_directory))
    if "--cli_dir_name" in argv:
        app_data = argv[argv.index("--app-data-dir") + 1]
        cli_directory = argv[argv.index("--cli_dir_name") + 1]
        settings_file = gemini_directory / app_data / cli_directory / "settings.json"
        launch.update(cliDirectory=cli_directory, settings=json.loads(settings_file.read_text()))
    record(launch)

    prompt_id = None
    prompt_type = None
    stop_sent = False
    permission_id = "permission:opaque-rpc"
    for line in sys.stdin:
        request = json.loads(line)
        record(request)
        method = request.get("method")
        native_id = request.get("id")
        if method == "initialize":
            send(id=native_id, result=dict(protocolVersion=1))
        elif method == "initialized":
            pass
        elif method == "session/new":
            send(id=native_id, result=dict(sessionId="test-native", **setup()))
        elif method == "session/load":
            assert request["params"]["sessionId"] == "test-native"
            send(id=native_id, result=setup())
        elif method == "session/set_config_option":
            params = request["params"]
            assert params["sessionId"] == "test-native"
            if params["configId"] == "mode":
                assert flavor == "preset-modern" and params["value"] in supported_modes
                mode = params["value"]
                state.write_text(mode)
                send(id=native_id, result=dict(configOptions=config_options()))
            else:
                assert flavor == "preset-legacy" and params["configId"] == "model"
                send(id=native_id, result=dict(configOptions=[dict(id="model", type="select", name="Model", currentValue=params["value"], options=[])]))
        elif method == "session/set_mode":
            assert flavor == "preset-legacy" and request["params"]["sessionId"] == "test-native"
            mode = request["params"]["modeId"]
            assert mode in supported_modes
            state.write_text(mode)
            send(id=native_id, result={})
        elif method == "session/prompt":
            assert request["params"]["sessionId"] == "test-native"
            prompt_id = native_id
            prompt_type = request["params"]["prompt"][0]["text"]
            stop_sent = False
            send(id=permission_id, method="session/request_permission", params=dict(sessionId="test-native",
                toolCall=dict(toolCallId="tool-1", kind="execute", title="Review fixture command"),
                options=[dict(optionId="allow/project:opaque", kind="allow_always", name="Allow in project"),
                         dict(optionId="allow/once:opaque", kind="allow_once", name="Allow once"),
                         dict(optionId="deny/once:opaque", kind="reject_once", name="Deny")]))
        elif method == "session/cancel":
            assert request["params"]["sessionId"] == "test-native"
            stop_sent = True
        elif method is None:
            assert native_id == permission_id
            outcome = request["result"]["outcome"]
            if prompt_type == "allow":
                assert outcome == dict(outcome="selected", optionId="allow/project:opaque")
            else:
                assert outcome == dict(outcome="cancelled")
                assert prompt_type != "stop" or stop_sent
            send(id=prompt_id, result=dict(stopReason="end_turn" if prompt_type == "allow" else "cancelled"))
        else:
            raise ValueError(method)
    """#
}
