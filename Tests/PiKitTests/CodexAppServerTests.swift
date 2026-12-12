import Foundation
import PiKit

extension ProtocolChecks {
    func testCodexSharedSendDoesNotHydrateHistory() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-codex-shared-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("codex")
        try Self.codexFixture.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        // The fixture process ignores the socket contents. The injected path
        // only makes CodexAppServer take the same shared-daemon branch that a
        // real CODEX_HOME control socket would select.
        let socket = folder.appendingPathComponent("fixture.sock")
        let client = CodexAppServer(executable: executable, useExistingDaemon: true, daemonSocket: socket)
        defer { Task { await client.shutdown() } }

        let active = "019bcf8a-aed3-7431-a9e9-bd2fd474329a"
        let created = try await client.startThread(cwd: folder.path, model: "fixture-model")
        precondition(created["thread"]["id"].string == active)
        let turn = try await client.startTurn(threadID: active, text: "你好🌿")
        precondition(turn["turn"]["id"].string == "turn-1")
    }

    func testCodexAppServerLifecycle() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-codex-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("codex")
        try Self.codexFixture.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let client = CodexAppServer(executable: executable, useExistingDaemon: false)
        var events = client.events.makeAsyncIterator()
        let active = "019bcf8a-aed3-7431-a9e9-bd2fd474329a"
        let saved = "019bcf8a-aed3-7431-a9e9-bd2fd474329b"
        let busy = "019bcf8a-aed3-7431-a9e9-bd2fd474329c"
        let writerHeld = "019bcf8a-aed3-7431-a9e9-bd2fd474329d"
        let child = "019bcf8a-aed3-7431-a9e9-bd2fd474329e"
        let oldChild = "019bcf8a-aed3-7431-a9e9-bd2fd474329f"
        async let account = client.account()
        async let models = client.listModels()
        let (identity, options) = try await (account, models)
        precondition(identity["account"]["type"].string == "chatgpt")
        precondition(options["data"].array.first?["id"].string == "fixture-model")

        let threads = try await client.listThreads(cursor: "fixture-cursor")
        precondition(threads["data"].array.first?["id"].string == saved)
        let disk = try await client.readThread(id: saved)
        precondition(disk["thread"]["status"]["type"].string == "notLoaded")
        let metadata = try await client.threadMetadata(id: saved)
        precondition(metadata["thread"]["turns"].array.isEmpty)
        let joined = try await client.resumeThread(id: saved)
        precondition(joined["thread"]["id"].string == saved)
        do {
            _ = try await client.resumeThread(id: busy)
            preconditionFailure("A still-active turn from another client must not be resumed")
        } catch let error as RPCError {
            precondition(error.message.contains("still has an active turn"))
        }
        do {
            _ = try await client.resumeThread(id: writerHeld)
            preconditionFailure("Codex writer conflicts must never acquire another writer")
        } catch let error as RPCError {
            precondition(error.message.contains("another Codex client"))
            precondition(error.data["code"] == .number(-32600))
        }
        let created = try await client.startThread(cwd: folder.path, model: "fixture-model")
        precondition(created["thread"]["id"].string == active)

        let turn = try await client.startTurn(threadID: active, text: "你好🌿")
        precondition(turn["turn"]["id"].string == "turn-1")
        let began = await events.next()
        precondition(began?["method"].string == "turn/started")
        let chunk = await events.next()
        precondition(chunk?["params"]["delta"].string == "你好🌿")
        let approval = await events.next()
        precondition(approval?["id"].string == "native-command-id")
        guard let token = approval?["plaudeApprovalToken"], !token.string.isEmpty else { preconditionFailure("Missing approval token") }
        for invalid in [JSON.string("native-command-id"), .string("old-token")] {
            do {
                try await client.respondToApproval(id: invalid, decision: "accept")
                preconditionFailure("A raw or stale ID must not answer a native request")
            } catch is RPCError {}
        }
        do {
            try await client.respondToApproval(id: token, decision: "acceptForSession")
            preconditionFailure("A one-time request must not grant session-level privileges")
        } catch is RPCError {}
        try await client.respondToApproval(id: token, decision: "accept")
        let question = await events.next()
        precondition(question?["method"].string == "item/tool/requestUserInput")
        guard let questionToken = question?["plaudeApprovalToken"] else { preconditionFailure("Missing question token") }
        try await client.answerQuestion(id: questionToken, answers: ["choice": ["Keep"]])
        do {
            _ = try await client.releaseThread(id: active)
            preconditionFailure("Releasing a running thread must not drop its approvals and progress")
        } catch is RPCError {}
        _ = try await client.interruptTurn(threadID: active, turnID: "turn-1")
        let finished = await events.next()
        precondition(finished?["params"]["turn"]["status"].string == "interrupted")
        let released = try await client.releaseThread(id: active)
        precondition(released["status"].string == "unsubscribed")
        do {
            try await client.respondToApproval(id: token, decision: "accept")
            preconditionFailure("A resolved approval must expire")
        } catch is RPCError {}

        let children = try await client.listSubagents(parentThreadID: saved)
        precondition(Set(children.map { $0["id"].string }) == [child, oldChild])
        let historicalChild = try await client.readSubagent(parentThreadID: saved, id: oldChild, observe: true)
        precondition(historicalChild["thread"]["status"]["type"].string == "notLoaded")
        do {
            _ = try await client.readSubagent(parentThreadID: busy, id: child, observe: true)
            preconditionFailure("An unrelated parent must not acquire a subagent subscription")
        } catch let error as RPCError {
            precondition(error.message.contains("does not belong"))
        }
        _ = try await client.readSubagent(parentThreadID: saved, id: child)
        let childApproval = await events.next()
        precondition(childApproval?["params"]["threadId"].string == child)
        let childToken = childApproval?["plaudeApprovalToken"] ?? .null
        do {
            try await client.respondToApproval(id: childToken, decision: "accept")
            preconditionFailure("Read-only child access must not authorize a pending native approval")
        } catch is RPCError {}
        let joinedChild = try await client.readSubagent(parentThreadID: saved, id: child, observe: true)
        precondition(joinedChild["thread"]["turns"].array.last?["id"].string == "child-turn")
        try await client.respondToApproval(id: childToken, decision: "decline")
        do {
            _ = try await client.interruptSubagent(parentThreadID: saved, id: child, turnID: "turn-1")
            preconditionFailure("The parent's native turn must not stop the child")
        } catch is RPCError {}
        _ = try await client.interruptSubagent(parentThreadID: saved, id: child, turnID: "child-turn")
        let childFinished = await events.next()
        precondition(childFinished?["params"]["threadId"].string == child)
        precondition(childFinished?["params"]["turn"]["status"].string == "interrupted")

        // Restart the process. Its RPC IDs are reused by the fixture, but the
        // adapter must bind the next review to a brand-new opaque token.
        await client.shutdown()
        _ = try await client.startThread(cwd: folder.path, model: "fixture-model")
        _ = try await client.startTurn(threadID: active, text: "你好🌿")
        _ = await events.next()
        _ = await events.next()
        let next = await events.next()
        precondition(next?["plaudeApprovalToken"] != token)
        await client.shutdown()
    }

    func testCodexNativeApprovalChoices() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-codex-approval-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("codex")
        try Self.codexFixture.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let client = CodexAppServer(executable: executable, useExistingDaemon: false)
        var events = client.events.makeAsyncIterator()
        let thread = try await client.startThread(cwd: folder.path, model: "fixture-model")["thread"]["id"].string
        _ = try await client.startTurn(threadID: thread, text: "Review native choices")
        _ = await events.next()

        func expectRejection(_ token: JSON, decision: String) async throws {
            do {
                try await client.respondToApproval(id: token, decision: decision)
                preconditionFailure("A stale, fabricated or unavailable approval option must not be accepted")
            } catch is RPCError {}
        }

        let command = await events.next() ?? .null
        let available = CodexApprovalChoice.choices(method: command["method"].string, params: command["params"])
        precondition(available.map(\.kind) == ["session", "policy", "denyPolicy", "cancel"])
        precondition(available[1].detail == "git status")
        try await expectRejection(.string("6501"), decision: available[1].id)
        try await expectRejection(command["plaudeApprovalToken"], decision: "accept")
        try await expectRejection(command["plaudeApprovalToken"], decision: "acceptWithExecpolicyAmendment:99")
        try await client.respondToApproval(id: command["plaudeApprovalToken"], decision: available[1].id)

        let reused = await events.next() ?? .null
        precondition(reused["id"] == command["id"] && reused["plaudeApprovalToken"] != command["plaudeApprovalToken"])
        try await expectRejection(command["plaudeApprovalToken"], decision: "acceptForSession")
        try await client.respondToApproval(id: reused["plaudeApprovalToken"], decision: "acceptForSession")

        let patch = await events.next() ?? .null
        precondition(patch["method"].string == "item/fileChange/requestApproval")
        try await client.respondToApproval(id: patch["plaudeApprovalToken"], decision: "acceptForSession")

        let grant = await events.next() ?? .null
        precondition(grant["method"].string == "item/permissions/requestApproval")
        try await expectRejection(grant["plaudeApprovalToken"], decision: "cancel")
        try await client.respondToApproval(id: grant["plaudeApprovalToken"], decision: "acceptForSession")

        let form = await events.next() ?? .null
        precondition(form["params"]["turnId"].isNull)
        try await expectRejection(form["plaudeApprovalToken"], decision: "accept")
        try await client.respondToApproval(id: form["plaudeApprovalToken"], decision: "cancel")

        let confirm = await events.next() ?? .null
        precondition(confirm["method"].string == "mcpServer/elicitation/request")
        try await client.respondToApproval(id: confirm["plaudeApprovalToken"], decision: "accept")

        let finished = await events.next() ?? .null
        precondition(finished["method"].string == "turn/completed")
        let explicitEmpty = CodexApprovalChoice.choices(method: command["method"].string,
                                                        params: .object(["availableDecisions": .array([])]))
        precondition(explicitEmpty.isEmpty)
        await client.shutdown()
    }

    func testCodexApprovalReviewerTransport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-codex-reviewer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("codex")
        try Self.codexFixture.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let client = CodexAppServer(executable: executable, useExistingDaemon: false)
        let thread = try await client.startThread(cwd: folder.path, model: "fixture-reviewer",
                                                  approvalPolicy: "on-request", approvalsReviewer: .guardianSubagent,
                                                  sandbox: "workspace-write")["thread"]["id"].string
        let guarded = try await client.startTurn(threadID: thread, text: "Use the guardian reviewer",
                                                  approvalPolicy: "on-request", approvalsReviewer: .guardianSubagent,
                                                  sandbox: "workspace-write")
        precondition(guarded["turn"]["id"].string == "guarded-turn")
        let requested = try await client.startTurn(threadID: thread, text: "Use the user reviewer",
                                                    approvalPolicy: "on-request", approvalsReviewer: .user,
                                                    sandbox: "workspace-write")
        precondition(requested["turn"]["id"].string == "user-turn")
        let fullAccess = try await client.startTurn(threadID: thread, text: "Use full access",
                                                     approvalPolicy: "never", approvalsReviewer: .user,
                                                     sandbox: "danger-full-access")
        precondition(fullAccess["turn"]["id"].string == "full-access-turn")
        await client.shutdown()
    }

    private static let codexFixture = #"""
    #!/usr/bin/python3
    import json
    import os
    import sys

    active = "019bcf8a-aed3-7431-a9e9-bd2fd474329a"
    saved = "019bcf8a-aed3-7431-a9e9-bd2fd474329b"
    busy = "019bcf8a-aed3-7431-a9e9-bd2fd474329c"
    writer_held = "019bcf8a-aed3-7431-a9e9-bd2fd474329d"
    child = "019bcf8a-aed3-7431-a9e9-bd2fd474329e"
    old_child = "019bcf8a-aed3-7431-a9e9-bd2fd474329f"
    child_requested = False
    child_joined = False
    child_declined = False
    child_stopped = False
    shared = "--sock" in sys.argv
    child_thread = {"id": child, "parentThreadId": saved, "status": {"type": "active"}, "updatedAt": 20,
                    "turns": [{"id": "child-turn", "status": "inProgress"}]}
    old_child_thread = {"id": old_child, "source": {"subAgent": {"thread_spawn": {"parent_thread_id": saved}}},
                        "status": {"type": "notLoaded"}, "updatedAt": 10, "turns": []}

    def send(message):
        payload = (json.dumps(message, ensure_ascii=False) + "\n").encode()
        if "🌿" in message.get("params", {}).get("delta", ""):
            cut = payload.index("🌿".encode()) + 2
            os.write(1, payload[:cut])
            os.write(1, payload[cut:])
        else:
            os.write(1, payload)

    def notify(method, **params):
        send(dict(method=method, params=params))

    def approval(request_id, method, turn="turn-1", **params):
        send({"id": request_id, "method": method, "params": dict(threadId=active, turnId=turn, **params)})

    scoped_command = {"acceptWithExecpolicyAmendment": {"execpolicy_amendment": ["git", "status"]}}
    denied_host = {"applyNetworkPolicyAmendment": {"network_policy_amendment": {"host": "fixture.invalid", "action": "deny"}}}
    approval_count = 0

    for line in sys.stdin:
        message = json.loads(line)
        method = message.get("method")
        fields = message.get("params", {})
        request_id = message.get("id")
        result = {}
        if method == "initialize":
            assert fields["clientInfo"]["name"] == "plaude"
            assert fields["capabilities"]["experimentalApi"]
        elif method == "initialized":
            continue
        elif method == "account/read":
            assert fields == {"refreshToken": False}
            result = {"account": {"type": "chatgpt"}}
        elif method == "model/list":
            result = {"data": [{"id": "fixture-model"}]}
        elif method == "thread/list":
            assert fields["currentAccountOnly"]
            if "includedThreadIds" in fields:
                assert set(fields["includedThreadIds"]) == {child, old_child}
                assert "subAgentThreadSpawn" in fields["sourceKinds"]
                # Standalone runtime may see a live child before its indexed row.
                result = {"data": [old_child_thread, {"id": busy, "parentThreadId": saved}]}
            else:
                assert fields["cursor"] == "fixture-cursor"
                result = {"data": [{"id": saved}]}
        elif method == "thread/read":
            thread_id = fields["threadId"]
            if shared and fields.get("includeTurns"):
                send({"id": request_id, "error": {"code": -32000, "message": "shared send must not hydrate turns"}})
                continue
            last = {"id": "saved-turn", "status": "inProgress" if thread_id == busy else "completed"}
            if thread_id == saved:
                last["items"] = [
                    {"type": "subAgentActivity", "kind": "started", "agentThreadId": child},
                    {"type": "collabAgentToolCall", "tool": "spawnAgent", "senderThreadId": saved, "receiverThreadIds": [old_child]},
                    {"type": "collabAgentToolCall", "tool": "spawnAgent", "senderThreadId": busy, "receiverThreadIds": [writer_held]},
                ]
            if thread_id == child:
                result = {"thread": child_thread}
                if fields.get("includeTurns") and not child_requested:
                    child_requested = True
                    send({"id": "child-native-approval", "method": "item/commandExecution/requestApproval", "params":
                          {"threadId": child, "turnId": "child-turn", "itemId": "cmd", "command": "pwd"}})
            elif thread_id == old_child:
                result = {"thread": old_child_thread}
            else:
                result = {"thread": {"id": thread_id, "status": {"type": "notLoaded"},
                                     "turns": [last] if fields.get("includeTurns") else []}}
        elif method == "thread/resume":
            if fields["threadId"] == writer_held:
                send({"id": request_id, "error": {"code": -32600, "message": "thread already has an active writer"}})
                continue
            if fields["threadId"] == child:
                child_joined = True
                result = {"thread": child_thread}
            else:
                assert fields == {"threadId": saved}
                result = {"thread": {"id": saved}}
        elif method == "thread/start":
            assert os.path.isdir(fields["cwd"])
            if fields["model"] == "fixture-reviewer":
                assert fields == {"cwd": fields["cwd"], "model": "fixture-reviewer", "approvalPolicy": "on-request",
                                  "approvalsReviewer": "guardian_subagent", "sandbox": "workspace-write"}
            else:
                assert fields == {"cwd": fields["cwd"], "model": "fixture-model"}
            result = {"thread": {"id": active}}
        elif method == "turn/start":
            text = fields["input"][0]["text"]
            reviewer_turn = {"Use the guardian reviewer": ("on-request", "guardian_subagent", "workspaceWrite", "guarded-turn"),
                             "Use the user reviewer": ("on-request", "user", "workspaceWrite", "user-turn"),
                             "Use full access": ("never", "user", "dangerFullAccess", "full-access-turn")}.get(text)
            if reviewer_turn:
                policy, reviewer, sandbox, turn_id = reviewer_turn
                assert fields == {"threadId": active, "input": [{"type": "text", "text": text, "text_elements": []}],
                                  "approvalPolicy": policy, "approvalsReviewer": reviewer,
                                  "sandboxPolicy": {"type": sandbox}}
                send({"id": request_id, "result": {"turn": {"id": turn_id, "status": "completed"}}})
                continue
            assert set(fields) == {"threadId", "input"} and fields["threadId"] == active
            turn = {"id": "turn-1", "status": "inProgress"}
            result = {"turn": turn}
            notify("turn/started", threadId=active, turn=turn)
            if text == "Review native choices":
                approval(6501, "item/commandExecution/requestApproval", itemId="command-with-options", command="git status --short",
                         availableDecisions=["acceptForSession", scoped_command, denied_host, "cancel"])
            else:
                assert fields["input"] == [{"type": "text", "text": "你好🌿", "text_elements": []}]
                notify("item/agentMessage/delta", threadId=active, turnId="turn-1", itemId="answer-1", delta="你好🌿")
                approval("native-command-id", "item/commandExecution/requestApproval", itemId="command-1", command="pwd")
        elif method == "turn/interrupt":
            if fields.get("threadId") == child:
                assert child_joined and child_declined and fields["turnId"] == "child-turn"
                assert not child_stopped
                child_stopped = True
                notify("turn/completed", threadId=child, turn={"id": "child-turn", "status": "interrupted"})
            else:
                assert fields == {"threadId": active, "turnId": "turn-1"}
                notify("turn/completed", threadId=active, turn={"id": "turn-1", "status": "interrupted"})
        elif method == "thread/unsubscribe":
            assert fields == {"threadId": active}
            result = {"status": "unsubscribed"}
        elif method is None and request_id == "native-command-id":
            assert message["result"] == {"decision": "accept"}
            send({"id": 901, "method": "item/tool/requestUserInput", "params":
                  {"threadId": active, "turnId": "turn-1", "itemId": "question-1",
                   "questions": [{"id": "choice", "question": "Keep it?", "options": [{"label": "Keep"}]}]}})
            continue
        elif method is None and request_id == 901:
            assert message["result"] == {"answers": {"choice": {"answers": ["Keep"]}}}
            continue
        elif method is None and request_id == 6501:
            if approval_count == 0:
                assert message["result"] == {"decision": scoped_command}
                approval(6501, "item/commandExecution/requestApproval", itemId="session-command", command="git status",
                         availableDecisions=["acceptForSession"])
            else:
                assert approval_count == 1 and message["result"] == {"decision": "acceptForSession"}
                approval("patch-native", "item/fileChange/requestApproval", itemId="patch-one", grantRoot=fields.get("cwd", "/fixture"))
            approval_count += 1
            continue
        elif method is None and request_id == "patch-native":
            assert message["result"] == {"decision": "acceptForSession"}
            approval("permission-native", "item/permissions/requestApproval", itemId="permission-one",
                     permissions={"network": {"enabled": True}, "fileSystem": None})
            continue
        elif method is None and request_id == "permission-native":
            assert message["result"] == {"permissions": {"network": {"enabled": True}}, "scope": "session"}
            approval("mcp-form", "mcpServer/elicitation/request", turn=None, serverName="fixture", mode="form",
                     message="Enter the requested value", requestedSchema={"type": "object", "properties": {"value": {"type": "string"}}})
            continue
        elif method is None and request_id == "mcp-form":
            assert message["result"] == {"action": "cancel", "content": None, "_meta": None}
            approval("mcp-confirm", "mcpServer/elicitation/request", turn=None, serverName="fixture", mode="form",
                     message="Continue?", requestedSchema={"type": "object", "properties": {}})
            continue
        elif method is None and request_id == "mcp-confirm":
            assert message["result"] == {"action": "accept", "content": {}, "_meta": None}
            notify("turn/completed", threadId=active, turn={"id": "turn-1", "status": "completed"})
            continue
        elif method is None and request_id == "child-native-approval":
            assert child_joined and message["result"] == {"decision": "decline"}
            child_declined = True
            continue
        else:
            raise RuntimeError("unexpected fixture request " + str(method))
        send({"id": request_id, "result": result})
    """#
}
