import Foundation
import PiKit
@testable import Plaude

@main struct CodexTranscriptEventsProbe {
    @MainActor static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("codex")
        try fixture.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let workspace = CodexWorkspace(server: CodexAppServer(executable: executable, useExistingDaemon: false))
        defer { workspace.shutdown() }

        let id = try await workspace.start(cwd: folder.path, text: "Run the fixture", model: nil)
        let live = try await waitForState(workspace, id) { state in
            state.messages.first { $0.id == "mcp" }?.detail == "Native progress"
        }
        let liveItems = live.messages.map(\.transcriptItem)
        let summary = liveItems.first { $0.id == "codex:summary" }
        precondition(summary?.kind == .thought && summary?.text == "First part\n\nSecond part")
        precondition(summary?.timestamp != nil && summary?.thoughtEndedAt == nil)
        let skill = liveItems.first { $0.id == "codex:skill" }
        precondition(skill?.isSkill == true && skill?.isToolPending == true && skill?.toolSubject == "fixture-skill")
        precondition(skill?.content.isEmpty == true && skill?.input["command"].isNull == true)
        let terminal = liveItems.first { $0.id == "codex:command" }
        precondition(terminal?.isToolPending == true && terminal?.input["command"].string == "pwd")
        precondition(terminal?.content.first?["text"].string == "Current directory\n")
        let explored = liveItems.first { $0.id == "codex:explored" }
        precondition(explored?.toolName == "read_file" && explored?.toolFilePath == "Sources/Code.swift")
        precondition(explored?.input["codexActions"].array.map { $0["kind"].string } == ["read", "search", "list", "execute"])
        precondition(explored?.input["codexActions"].array[1]["query"].string == "token")
        precondition(explored?.input["command"].string == "cat Sources/Code.swift; rg token Sources; ls Tests; pwd")
        precondition(explored?.content.first?["text"].string == "Native command output\n")
        let plan = liveItems.first { $0.codePlan != nil }
        precondition(plan?.codePlan?.first?["content"].string == "Read sources")
        precondition(plan?.codePlan?.first?["status"].string == "in_progress")
        let patch = liveItems.first { $0.id == "codex:patch" }
        precondition(patch?.toolFilePath == "Code.swift" && patch?.content.first?["text"].string.contains("+new") == true)
        let review = workspace.approvalRequests(for: id).first ?? .null
        precondition(review["kind"].string == "patch" && review["toolItemID"].string == "codex:patch")
        precondition(review["path"].string == "Code.swift" && review["diff"].string.contains("+new"))
        precondition(review["options"].array.map { $0["id"].string } == ["accept", "acceptForSession", "decline", "cancel"])
        precondition(!review.pretty.contains("private-native-review-id"))
        precondition(!live.wire.pretty.contains("PRIVATE"))

        try Data().write(to: folder.appendingPathComponent("finish"))
        let finished = try await waitForState(workspace, id) { !$0.running && $0.status == "completed" }
        let completedItems = finished.messages.map(\.transcriptItem)
        let completedSummary = completedItems.first { $0.id == "codex:summary" }
        precondition(completedSummary?.text == "Published summary")
        precondition(completedSummary?.thoughtEndedAt == Date(timeIntervalSince1970: 1004))
        precondition(completedItems.first { $0.id == "codex:proposed-plan" }?.kind == .assistant)
        precondition(completedItems.first { $0.id == "codex:command" }?.status == "declined")
        precondition(completedItems.first { $0.id == "codex:explored" }?.toolName == "read_file")
        precondition(completedItems.filter { $0.toolName == "view_image" }.map(\.toolFilePath) == ["Images/first.png", "Images/second.jpg"])
        precondition(completedItems.first { $0.toolName == "codex_image_generation" }?.toolFilePath == "Images/generated.png")
        precondition(completedItems.first { $0.id == "codex:skill" }?.content.isEmpty == true)
        precondition(completedItems.first { $0.id == "codex:mcp" }?.content.first?["text"].string == "Native result")
        precondition(workspace.approvalRequests(for: id).isEmpty)
        precondition(!finished.wire.pretty.contains("PRIVATE"))

        let reopened = try await workspace.load(id, liveRead: true)
        let history = reopened.messages.map(\.transcriptItem)
        precondition(history.first { $0.id == "codex:summary" }?.text == "Published summary")
        precondition(history.first { $0.id == "codex:summary" }?.timestamp == Date(timeIntervalSince1970: 1000))
        precondition(history.first { $0.id == "codex:user" }?.text == "Run the fixture\n$fixture-skill")
        precondition(history.first { $0.id == "codex:skill" }?.content.isEmpty == true)
        precondition(history.first { $0.id == "codex:explored" }?.input["codexActions"].array.count == 4)
        precondition(!reopened.wire.pretty.contains("PRIVATE"))
        print("PASS: native Codex transcript projection, including parsed exploration, image events, and permission context")
    }

    @MainActor private static func waitForState(_ workspace: CodexWorkspace, _ id: String,
                                                 _ predicate: (CodexThreadViewState) -> Bool) async throws -> CodexThreadViewState {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if let state = workspace.states[id], predicate(state) { return state }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw RPCError("Codex fixture did not reach the expected transcript state.")
    }

    private static let fixture = #"""
    #!/usr/bin/env python3
    import json
    from pathlib import Path
    import sys
    import time

    thread_id = "019bcf8a-aed3-7431-a9e9-bd2fd474329a"
    turn_id = "019bcf8a-aed3-7431-a9e9-bd2fd474329b"
    user = dict(type="userMessage", id="user", content=[dict(type="text", text="Run the fixture"),
                dict(type="skill", name="fixture-skill", path="/skills/fixture-skill/SKILL.md")])
    summary = dict(type="reasoning", id="summary", summary=[], content=["PRIVATE reasoning"], startedAtMs=1000000)
    skill = dict(type="commandExecution", id="skill", command="cat /skills/fixture-skill/SKILL.md", status="inProgress",
                 commandActions=[dict(type="read", name="SKILL.md", path="/skills/fixture-skill/SKILL.md")])
    command = dict(type="commandExecution", id="command", command="pwd", status="inProgress", commandActions=[])
    explored = dict(type="commandExecution", id="explored", status="inProgress",
                    command="cat Sources/Code.swift; rg token Sources; ls Tests; pwd", commandActions=[
                        dict(type="read", command="cat Sources/Code.swift", name="Code.swift", path="Sources/Code.swift"),
                        dict(type="search", command="rg token Sources", query="token", path="Sources"),
                        dict(type="listFiles", command="ls Tests", path="Tests"),
                        dict(type="unknown", command="pwd")])
    images = [dict(type="imageView", id="image-a", path="Images/first.png"),
              dict(type="imageView", id="image-b", path="Images/second.jpg")]
    generation = dict(type="imageGeneration", id="generation", status="completed", savedPath="Images/generated.png",
                      result="PRIVATE generated image bytes")
    patch = dict(type="fileChange", id="patch", changes=[], status="inProgress")
    changes = [dict(path="Code.swift", kind=dict(type="update"), diff="@@ -1 +1 @@\n-old\n+new")]
    mcp = dict(type="mcpToolCall", id="mcp", server="fixture", tool="read", status="inProgress", arguments={"path": "README.md"})
    proposed_plan = dict(type="plan", id="proposed-plan", text="# Proposed change")
    history = []
    cwd = ""

    def emit(message):
        print(json.dumps(message), flush=True)

    def event(method, **fields):
        emit(dict(method=method, params=dict(threadId=thread_id, turnId=turn_id, **fields)))

    def response(message, result):
        emit(dict(id=message["id"], result=result))

    for line in sys.stdin:
        request = json.loads(line)
        method = request.get("method")
        if method == "initialize":
            response(request, {})
        elif method == "thread/start":
            cwd = request["params"]["cwd"]
            response(request, {"thread": dict(id=thread_id, cwd=cwd, status={"type": "idle"})})
        elif method == "turn/start":
            turn = dict(id=turn_id, status="inProgress", items=[])
            response(request, {"turn": turn})
            event("turn/started", turn=turn)
            for item in [user, summary, skill, command, explored, patch, mcp]:
                event("item/started", item=item)
            event("item/reasoning/summaryTextDelta", itemId="summary", summaryIndex=1, delta="Second part")
            event("item/reasoning/summaryTextDelta", itemId="summary", summaryIndex=0, delta="First part")
            event("item/reasoning/textDelta", itemId="summary", contentIndex=0, delta="PRIVATE delta")
            event("item/commandExecution/outputDelta", itemId="skill", delta="PRIVATE skill instructions")
            event("item/commandExecution/outputDelta", itemId="command", delta="Current directory\n")
            event("item/commandExecution/outputDelta", itemId="explored", delta="Native command output\n")
            emit(dict(id="private-native-review-id", method="item/fileChange/requestApproval", params=dict(
                threadId=thread_id, turnId=turn_id, itemId="patch")))
            event("item/fileChange/patchUpdated", itemId="patch", changes=changes)
            event("turn/plan/updated", plan=[dict(step="Read sources", status="inProgress")])
            event("item/mcpToolCall/progress", itemId="mcp", message="Native progress")
            deadline = time.monotonic() + 8
            while not Path(__file__).with_name("finish").exists() and time.monotonic() < deadline:
                time.sleep(0.02)
            history = [user,
                       dict(summary, summary=["Published summary"], completedAtMs=1004000),
                       dict(skill, status="completed", aggregatedOutput="PRIVATE completed skill"),
                       dict(command, status="declined"), dict(explored, status="completed", aggregatedOutput="Native command output\n"),
                       dict(patch, status="completed", changes=changes), *images, generation,
                       dict(mcp, status="completed", result={"content": [{"type": "text", "text": "Native result"}]}),
                       proposed_plan]
            for item in history[1:]:
                if item["id"] == "explored":
                    item = dict(item, commandActions=[])
                event("item/completed", item=item)
            event("turn/completed", turn=dict(id=turn_id, status="completed", items=[]))
        elif method == "thread/read":
            response(request, {"thread": dict(id=thread_id, cwd=cwd, status={"type": "idle"},
                     turns=[dict(id=turn_id, status="completed", items=history)])})
        elif "id" in request:
            response(request, {})
    """#
}
