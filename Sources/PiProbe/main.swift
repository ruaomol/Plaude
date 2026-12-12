import Foundation
import CryptoKit
import CoreGraphics
import CoreText
import ImageIO
import PiKit

/// Opt-in live integration probe. Always uses the real, installed `pi acp`.
@main struct PiProbe {
    @MainActor static func main() async {
        let client = ACPClient()
        let arguments = CommandLine.arguments
        let profile: String
        if let index = arguments.firstIndex(of: "--profile"), index + 1 < arguments.count { profile = arguments[index + 1] }
        else { profile = "default" }
        var transcript = Transcript(), updates = 0, permissions = 0
        var questionWire: [JSON] = []
        var currentSession = ""
        var toolStarted = false
        var dispatchedAt: Double?
        var firstEventMS: Double?, firstTextMS: Double?, firstVisibleTextMS:Double?, firstToolMS: Double?
        var liveCallEndings: [JSON] = []
        var report: [String: JSON] = [:]
        report["runtimeRoot"] = .string(PiRuntime.root.path)
        report["piHome"] = .string(PiRuntime.home.path)
        report["executable"] = .string(PiRuntime.executable)
        client.onUpdate = { id, update in
            guard id == currentSession else { return }
            let ending = update["_meta"]["plaude"]["callEnding"]
            if !ending.isNull {
                liveCallEndings.append(ending)
                return
            }
            updates += 1; transcript.apply(update)
            if let dispatchedAt {
                let elapsed = (ProcessInfo.processInfo.systemUptime - dispatchedAt) * 1000
                if firstEventMS == nil { firstEventMS = elapsed }
                if firstTextMS == nil, update["sessionUpdate"].string == "agent_message_chunk" { firstTextMS = elapsed }
                if firstVisibleTextMS == nil,!CompanionReplyProjection.text(transcript.items,streaming:true).isEmpty { firstVisibleTextMS=elapsed }
                if firstToolMS == nil, update["sessionUpdate"].string == "tool_call" { firstToolMS = elapsed }
            }
            if CommandLine.arguments.contains("--question-check"), ["tool_call", "tool_call_update"].contains(update["sessionUpdate"].string) { questionWire.append(update) }
            if update["sessionUpdate"].string == "tool_call" { toolStarted = true }
        }
        client.onPermission = { id, params in
            permissions += 1
            // This probe's fixed task only writes its own temporary test file.
            // Ordinary tasks render the original choices; direct calls use
            // native session authorization. The desktop call check asserts zero requests.
            let option = params["options"].array.first { $0["kind"].string == "allow_once" }
            try? client.permission(id: id, optionID: option?["optionId"].string)
        }
        do {
            if arguments.contains("--computer-use-check") {
                // Read-only native readiness: no session/model/microphone or
                // permission prompts. Refresh the owned adapter transactionally.
                try await DesktopBridge.install(profile:profile)
                let status=try await CLICommand.output(executable:PiRuntime.executable,profile:profile,arguments:["computer-use","status"],timeout:20)
                let permission=try await CLICommand.json(executable:PiRuntime.executable,profile:profile,arguments:["computer-use","permissions","status","--json"])
                report["driverStatus"] = .string(String(decoding:status,as:UTF8.self))
                report["permissions"] = permission
                report["sourceCommit"] = .string((try String(contentsOf:PiRuntime.root.appendingPathComponent("source-commit"),encoding:.utf8)).trimmingCharacters(in:.whitespacesAndNewlines))
                report["passed"] = .bool(permission["ready"] == .bool(true))
                report["requestedPermissions"] = .bool(false)
                print(JSON.object(report).pretty);return
            }
            if CommandLine.arguments.contains("--cron-check") {
                let name = "Plaude QA paused " + UUID().uuidString
                let before = Set(try ScheduledJob.read().map(\.id))
                var createdID: String?
                let script = PiRuntime.home.appendingPathComponent("scripts/plaude-cron-qa-\(UUID().uuidString).sh")
                defer { try? FileManager.default.removeItem(at: script) }
                do {
                    _ = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["cron", "create", "0 8 * * 1-5", "Plaude paused fixture. Do not run.", "--name", name, "--deliver", "local", "--paused", "--paused-reason", "Isolated UI integration check"])
                    guard let job = try ScheduledJob.read().first(where: { $0.name == name }), !job.enabled else { throw RPCError("Paused cron creation failed") }
                    createdID = job.id
                    _ = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["cron", "edit", job.id, "--name", name + " edited", "--schedule", "every 2h", "--prompt", "Updated paused fixture."])
                    guard let edited = try ScheduledJob.read().first(where: { $0.id == job.id }), edited.schedule == "every 120m", !edited.enabled, edited.prompt == "Updated paused fixture." else { throw RPCError("Cron edit round trip failed") }
                    _ = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["cron", "remove", job.id])
                    createdID = nil
                    guard Set(try ScheduledJob.read().map(\.id)) == before else { throw RPCError("Cron fixture cleanup did not preserve existing jobs") }
                    report["pausedCreateEditReadRemove"] = .bool(true)
                    report["existingJobsPreserved"] = .bool(true)
                    report["enabledAnyAgentJob"] = .bool(false)
                    let readiness = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["gateway", "ensure", "--json", "--timeout", "30"], timeout: 40)
                    let gateway = try JSONDecoder().decode(JSON.self, from: readiness)
                    guard gateway["state"].string == "ready" else { throw RPCError("Original gateway did not become ready") }
                    report["gatewayReady"] = .bool(true)
                    try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try "#!/bin/bash\nprintf 'PLAUDE_SCHEDULE_OK\\n'\n".write(to: script, atomically: true, encoding: .utf8)
                    _ = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["cron", "create", "every 2h", "--name", name + " script", "--deliver", "local", "--paused", "--no-agent", "--script", script.lastPathComponent])
                    guard let scriptJob = try ScheduledJob.read().first(where: { $0.name == name + " script" }), !scriptJob.enabled else { throw RPCError("Paused script fixture failed") }
                    createdID = scriptJob.id
                    _ = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["cron", "resume", scriptJob.id])
                    _ = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["cron", "run", scriptJob.id], timeout: 90)
                    let outputDirectory = PiRuntime.home.appendingPathComponent("cron/output/\(scriptJob.id)")
                    let outputs = (try? FileManager.default.contentsOfDirectory(at: outputDirectory, includingPropertiesForKeys: nil)) ?? []
                    guard try outputs.contains(where: { (try String(contentsOf: $0, encoding: .utf8)).contains("PLAUDE_SCHEDULE_OK") }) else { throw RPCError("Real cron execution produced no proof") }
                    _ = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["cron", "remove", scriptJob.id])
                    createdID = nil
                    try? FileManager.default.removeItem(at: outputDirectory)
                    report["realScriptRunAndOutput"] = .bool(true)
                    report["passed"] = .bool(true)
                    print(JSON.object(report).pretty); return
                } catch {
                    if let createdID { _ = try? await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["cron", "remove", createdID]) }
                    throw error
                }
            }
            try await client.start(executable: ACPClient.discoverExecutable(), profile: profile)
            report["profile"] = .string(profile)
            report["agent"] = client.agentInfo
            if arguments.contains("--desktop-work-sessions-check") {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-work-sessions-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                let created = try await client.request("session/new", params: ["cwd": .string(folder.path), "mcpServers": .array([])])
                currentSession = created["sessionId"].string; try registerFixtures([currentSession])
                let marker = "CHILD_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10)
                let text = "This is an isolated local collaboration integration check. Call work_sessions once with action=start, title=Desktop child check, text=\"Reply only \(marker). Do not call tools or read files.\". Then reply WAITING and end this turn. Do not use any other tools. When a work_session_result arrives later, reply only its exact result."
                _ = try await DesktopBridge.call("begin", session: currentSession, fields: ["workspace": .string(folder.path), "mode": .string("execute"), "ordinal": .number(0), "text": .string(text)])
                _ = try await client.request("session/prompt", params: ["sessionId": .string(currentSession), "prompt": .array([.object(["type": .string("text"), "text": .string(text)])])], timeout: 180)
                report["parentSessionID"] = .string(currentSession)
                report["initialReply"] = .string(transcript.items.map(\.text).joined(separator: "\n"))
                report["tools"] = .array(transcript.items.filter { $0.kind == .tool }.map { .string($0.toolName) })
                var child: JSON = .null
                for _ in 0..<90 {
                    let response = try await client.request("_plaude/work_sessions", params: ["action": .string("list")])
                    child = response["sessions"].array.first { $0["parentID"].string == currentSession } ?? .null
                    if !child.isNull, child["status"].string == "completed", child["reported"] == .bool(true), child["reportStatus"].string == "terminal" { break }
                    if !child["readError"].isNull { throw RPCError("Child refresh failed: " + child["readError"].string) }
                    if child.isNull, !transcript.items.contains(where: { $0.kind == .tool }) { break }
                    try await Task.sleep(for: .seconds(1))
                }
                guard !child.isNull else { throw RPCError("The real model did not start a native work session") }
                try registerFixtures([child["sessionID"].string])
                guard child["result"].string.contains(marker), child["reported"] == .bool(true), child["reportStatus"].string == "terminal" else { throw RPCError("Child did not complete and report: " + child.pretty) }
                guard transcript.items.contains(where: { $0.kind == .assistant && $0.text.contains(marker) }) else { throw RPCError("Parent did not receive the child's attributed queued result") }
                let reportID = child["reportAdmissionID"].string
                let again = try await client.request("_plaude/work_sessions", params: ["action": .string("list")])
                guard again["sessions"].array.first(where: { $0["id"] == child["id"] })?["reportAdmissionID"].string == reportID else { throw RPCError("A refresh duplicated the child report") }
                var childTranscript = Transcript()
                client.onUpdate = { id, update in if id == child["sessionID"].string { childTranscript.apply(update) } }
                _ = try await client.request("session/load", params: ["sessionId": child["sessionID"], "cwd": .string(folder.path), "mcpServers": .array([])])
                guard childTranscript.items.contains(where: { $0.text.contains(marker) }) else { throw RPCError("The full child history could not be opened") }
                _ = try await client.request("session/prompt", params: ["sessionId": child["sessionID"], "prompt": .array([.object(["type": .string("text"), "text": .string("Reply only CONTINUED. Do not call tools.")])])], timeout: 180)
                guard childTranscript.items.contains(where: { $0.text.contains("CONTINUED") }) else { throw RPCError("The full child conversation could not continue") }
                report["passed"] = .bool(true); report["parentSessionID"] = .string(currentSession)
                report["childSessionID"] = child["sessionID"]; report["nativeCreateSubmitReceipt"] = .bool(true)
                report["attributedQueuedReturnOnce"] = .bool(true); report["openAndContinueChild"] = .bool(true)
                report["permissionRequests"] = .number(Double(permissions))
                client.stop(); print(JSON.object(report).pretty); return
            }
            if arguments.contains("--desktop-side-chat-check") {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-side-chat-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                let created = try await client.request("session/new", params: ["cwd": .string(folder.path), "mcpServers": .array([])])
                currentSession = created["sessionId"].string
                try registerFixtures([currentSession])
                let marker = "RAIL_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10)
                transcript.user("Remember " + marker)
                _ = try await client.request("session/prompt", params: ["sessionId": .string(currentSession), "prompt": .array([.object([
                    "type": .string("text"), "text": .string("This is an isolated desktop integration check. Remember the codeword \(marker). Do not use tools or access files. Reply only READY.")])])], timeout: 180)
                let before = transcript.items, beforeUpdates = updates
                let answer = try await client.sideQuestion(sessionID: currentSession, requestID: UUID(), question: "What codeword did I ask you to remember? Reply only the codeword. Do not call tools.")
                guard answer.contains(marker) else { throw RPCError("Side question did not receive the parent context") }
                guard transcript.items == before, updates == beforeUpdates, permissions == 0 else { throw RPCError("Side question changed the parent stream or requested tools") }
                var replay = Transcript()
                client.onUpdate = { id, update in if id == currentSession { replay.apply(update) } }
                _ = try await client.request("session/load", params: ["sessionId": .string(currentSession), "cwd": .string(folder.path), "mcpServers": .array([])])
                guard !replay.items.contains(where: { $0.text.contains("What codeword did I ask") }), replay.items.filter({ $0.kind == .user }).count == 1 else { throw RPCError("Side question leaked into persisted parent history") }
                report["sessionID"] = .string(currentSession); report["contextSnapshot"] = .bool(true)
                report["mainStreamUnchanged"] = .bool(true); report["mainHistoryUnchanged"] = .bool(true)
                report["backend"] = .string("Pi prompt.btw"); report["passed"] = .bool(true)
                client.stop(); print(JSON.object(report).pretty); return
            }
            if arguments.contains("--call-screen-latency-check") {
                let created=try await client.request("session/new",params:["cwd":.string(PiRuntime.workspace.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                report["model"]=created["models"]["currentModelId"]
                var samples:[JSON]=[],pixels=Data(),expected=""
                for ordinal in 0...6 {
                    let visual=ordinal>0 && ordinal%2 == 1
                    if visual {
                        expected=String(Int.random(in:100000...999999))
                        let context=CGContext(data:nil,width:640,height:260,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
                        context.setFillColor(CGColor(gray:1,alpha:1));context.fill(CGRect(x:0,y:0,width:640,height:260))
                        context.textPosition=CGPoint(x:130,y:90)
                        let text=NSAttributedString(string:expected,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):CTFontCreateWithName("Menlo-Bold" as CFString,94,nil),NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(gray:0,alpha:1)])
                        CTLineDraw(CTLineCreateWithAttributedString(text),context)
                        let data=NSMutableData(),destination=CGImageDestinationCreateWithData(data,"public.jpeg" as CFString,1,nil)!
                        CGImageDestinationAddImage(destination,context.makeImage()!,[kCGImageDestinationLossyCompressionQuality:0.85] as CFDictionary)
                        guard CGImageDestinationFinalize(destination) else { throw RPCError("Synthetic image encoding failed") }
                        pixels=data as Data
                    }
                    let prompt=ordinal == 0 ? "你在吗，回一句就行。":visual ? "白底中央现在是哪六个数字？只说实际看见的数字。":"先不讨论画面了，随便接句话就行。"
                    let sharing:JSON=ordinal == 0 ? .null:.object(["generation":.string("synthetic-latency"),"hasFrame":.bool(true),"source":.object(["kind":.string("window"),"title":.string("Synthetic latency fixture")])])
                    let beginAt=ProcessInfo.processInfo.systemUptime
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:["workspace":.string(PiRuntime.workspace.path),"mode":.string("execute"),"ordinal":.number(Double(ordinal)),"text":.string(prompt),"companionStyle":.string("call"),"screenSharing":sharing,"screenRevision":.number(Date.now.timeIntervalSince1970)])
                    let bridgeMS=(ProcessInfo.processInfo.systemUptime-beginAt)*1000
                    var blocks:[JSON]=[.object(["type":.string("text"),"text":.string(prompt)])]
                    if ordinal>0 { blocks.append(.object(["type":.string("image"),"mimeType":.string("image/jpeg"),"data":.string(pixels.base64EncodedString())])) }
                    transcript=Transcript();firstTextMS=nil;firstVisibleTextMS=nil;firstToolMS=nil
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let response=try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array(blocks)],timeout:120)
                    let totalMS=(ProcessInfo.processInfo.systemUptime-dispatchedAt!)*1000;dispatchedAt=nil
                    let final=try await DesktopBridge.call("end",session:currentSession,fields:["ordinal":.number(Double(ordinal))])
                    let answer=CompanionReplyProjection.text(transcript.items,streaming:false)
                    samples.append(.object(["kind":.string(ordinal == 0 ? "text":visual ? "screen-read":"screen-chat"),"answer":.string(answer),"expectedDigits":visual ? .string(expected):.null,"visualMatch":.bool(!visual || answer.contains(expected)),"firstTextMS":firstTextMS.map(JSON.number) ?? .null,"firstVisibleTextMS":firstVisibleTextMS.map(JSON.number) ?? .null,"bridgeMS":.number(bridgeMS),"completedMS":.number(totalMS),"usage":response["usage"]]))
                    report["samples"] = .array(samples)
                    guard response["stopReason"].string == "end_turn",firstToolMS == nil,!answer.isEmpty,final["callEnding"].isNull else { throw RPCError("Ordinary shared call did not remain connected and tool-free") }
                    if visual,!answer.contains(expected) { throw RPCError("Model did not read the fresh random pixels") }
                }
                report["passed"] = .bool(true);report["syntheticScreenOnly"] = .bool(true);report["microphoneCaptured"] = .bool(false)
                client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-screen-check") {
                let folder=FileManager.default.temporaryDirectory.appendingPathComponent("plaude-screen-qa-"+UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                defer { try? FileManager.default.removeItem(at:folder) }
                let imageURL=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/clawd-screen-share/synthetic-frame.jpg")
                let image=try Data(contentsOf:imageURL)
                var creation:[String:JSON]=["cwd":.string(folder.path),"mcpServers":.array([])]
                creation["_meta"] = .object(["plaude":.object(["companionStyle":.string("call")])])
                let created=try await client.request("session/new",params:creation)
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                report["model"]=created["models"]["currentModelId"]
                var samples:[JSON]=[]
                let lifetime = UUID().uuidString
                let prompts=["你还在吗？回我一句就好。","白色区域写着哪三个数字？只回答你实际看见的数字，不要调用工具。",CompanionDialogue.screenObservation,"今天先聊到这，拜拜。"]
                for (ordinal,prompt) in prompts.enumerated() {
                    transcript=Transcript();firstTextMS=nil;firstToolMS=nil;firstVisibleTextMS=nil
                    liveCallEndings.removeAll()
                    let turnToken = UUID().uuidString
                    let sharing:JSON=ordinal == 0 ? .null:.object(["generation":.string("synthetic-qa"),"hasFrame":.bool(true),"source":.object(["kind":.string("window"),"title":.string("Synthetic QA fixture")])])
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:["workspace":.string(folder.path),"mode":.string("execute"),"ordinal":.number(Double(ordinal)),"text":.string(prompt),"companionStyle":.string("call"),"screenSharing":sharing,"screenRevision":.number(Date.now.timeIntervalSince1970),"callLifetime":.string(lifetime),"companionTurnToken":.string(turnToken),"companionInputRevision":.number(Double(ordinal))])
                    var blocks:[JSON]=[.object(["type":.string("text"),"text":.string(prompt)])]
                    if ordinal>0 { blocks.append(.object(["type":.string("image"),"mimeType":.string("image/jpeg"),"data":.string(image.base64EncodedString())])) }
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let response=try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array(blocks)],timeout:120)
                    let completed=(ProcessInfo.processInfo.systemUptime-dispatchedAt!)*1000
                    let final=try await DesktopBridge.call("end",session:currentSession,fields:["ordinal":.number(Double(ordinal))])
                    let answer=CompanionReplyProjection.text(transcript.items,streaming:false)
                    let tools=transcript.items.filter { $0.kind == .tool }.map(\.toolName)
                    samples.append(.object(["kind":.string(ordinal == 0 ? "text":ordinal == 1 ? "screen-user":ordinal == 2 ? "screen-initiative":"screen-farewell"),"answer":.string(answer),"firstTextMS":firstTextMS.map(JSON.number) ?? .null,"firstVisibleTextMS":firstVisibleTextMS.map(JSON.number) ?? .null,"completedMS":.number(completed),"usage":response["usage"],"callDisposition":final["callDisposition"],"callEnding":final["callEnding"],"tools":.array(tools.map(JSON.string)),"stopReason":response["stopReason"]]))
                    report["samples"] = .array(samples)
                    guard response["stopReason"].string == "end_turn",tools.allSatisfy({ $0 == "tool_describe" || (ordinal == 3 && $0 == "end_voice_call") }) else { throw RPCError("Screen observation did not complete without an operational tool call") }
                    if ordinal == 1 {
                        let digits = answer.filter { $0.isASCII && $0.isNumber }
                        guard digits == "417" || ["四一七", "四百一十七"].contains(where: answer.contains) else { throw RPCError("The selected model did not read the synthetic screen's number") }
                    }
                    if ordinal == 2 { guard final["callDisposition"]["accepted"] == .bool(true),["continue","listen"].contains(final["callDisposition"]["state"].string) else { throw RPCError("The screen observation did not produce an accepted native outcome") } }
                    if ordinal == 3 {
                        guard final["callEnding"]["reason"].string == "farewell",final["callEnding"]["ordinal"].integer == ordinal,!answer.isEmpty else { throw RPCError("User farewell did not end the shared-screen conversation") }
                        let accepted = liveCallEndings.first ?? .null
                        let matched = liveCallEndings.count == 1 && accepted["turnToken"] == .string(turnToken) && accepted["lifetime"] == .string(lifetime) && accepted["inputRevision"] == .number(Double(ordinal)) && accepted["ordinal"] == .number(Double(ordinal)) && accepted["reason"] == .string("farewell")
                        report["matchedLiveReceiptBeforePromptReturned"] = .bool(matched)
                        guard matched else { throw RPCError("The shared-screen farewell did not receive a live hangup receipt") }
                    } else {
                        guard liveCallEndings.isEmpty, final["callEnding"].isNull else { throw RPCError("A passive or ordinary shared-screen turn ended the call") }
                    }
                }
                report["samples"] = .array(samples);report["syntheticScreenOnly"] = .bool(true);report["microphoneCaptured"] = .bool(false)
                report["systemPickerExercised"] = .bool(false);report["passed"] = .bool(true)
                client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-netease-check") || arguments.contains("--call-bilibili-check") || arguments.contains("--call-app-open-check") {
                let created=try await client.request("session/new",params:["cwd":.string(PiRuntime.workspace.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                report["model"]=created["models"]["currentModelId"]
                let lifetime=UUID().uuidString
                var prompts=arguments.contains("--call-bilibili-check") ? ["请打开 Mac 上的哔哩哔哩客户端，回到主界面搜索‘哔哩哔哩纪录片’，确认出现搜索结果。只操作桌面客户端，不用浏览器，不点赞关注收藏或发消息。", "在刚才这个哔哩哔哩客户端的搜索结果打开一个公开视频并播放，确认实际进入播放器。", "暂停这个哔哩哔哩客户端的视频，确认已暂停，电话继续。"] : ["请打开 Mac 上的网易云音乐客户端，在客户端重新输入并搜索‘晴天 周杰伦’，确认看到搜索结果。只操作网易云客户端，不用网页或通话音乐工具，不收藏或改歌单。", "在这个网易云客户端里播放刚才搜到的 周杰伦的《晴天》，确认播放按钮变成暂停。", "暂停网易云客户端的播放，确认按钮变回播放；电话继续。"]
                if let index=arguments.firstIndex(of:"--call-app-open-check") {
                    guard index+1<arguments.count,!arguments[index+1].hasPrefix("--") else { throw RPCError("Name the app for the native open check") }
                    prompts=["请打开桌面的\(arguments[index+1])。只打开客户端并确认窗口，不搜索、不播放、不点其他内容，电话继续。"]
                }
                if let index=arguments.firstIndex(of:"--client-prompts"),index+1<arguments.count {
                    let candidate=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:arguments[index+1])))
                    guard let values=candidate as? [String],!values.isEmpty,values.count<=8,values.allSatisfy({!$0.isEmpty && $0.count<=2000}) else {throw RPCError("Invalid real-client QA instructions")}
                    prompts=values
                }
                var samples:[JSON]=[]
                for (ordinal,prompt) in prompts.enumerated() {
                    transcript=Transcript();firstTextMS=nil;firstToolMS=nil
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:["workspace":.string(PiRuntime.workspace.path),"mode":.string("execute"),"ordinal":.number(Double(ordinal)),"text":.string(prompt),"companionStyle":.string("call"),"callLifetime":.string(lifetime)])
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let result=try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:180)
                    let total=(ProcessInfo.processInfo.systemUptime-dispatchedAt!)*1000;dispatchedAt=nil
                    let ended=try await DesktopBridge.call("end",session:currentSession,fields:["ordinal":.number(Double(ordinal))])
                    let tools=transcript.items.filter{$0.kind == .tool}.map(\.toolName)
                    samples.append(.object(["prompt":.string(prompt),"answer":.string(CompanionReplyProjection.text(transcript.items)),"tools":.array(tools.map(JSON.string)),"firstToolMS":firstToolMS.map(JSON.number) ?? .null,"totalMS":.number(total)]))
                    report["samples"] = .array(samples)
                    guard result["stopReason"].string == "end_turn",ended["callEnding"].isNull,!tools.isEmpty,tools.allSatisfy({["clawd_control_computer","computer_use","agent_desktop","clawd_control_desktop"].contains($0)}) else { throw RPCError("Desktop-client request used another route or did not finish") }
                }
                report["realClientExercised"] = .bool(true);report["routePassed"] = .bool(true)
                report["clientOutcomeVerified"] = .bool(false) // Independent frame/control review is still required.
                report["passed"] = .bool(true)
                client.stop();print(JSON.object(report).pretty);return
            }
            if let index=arguments.firstIndex(of:"--call-desktop-check"),index+1<arguments.count {
                let fixture=arguments[index+1]
                let created=try await client.request("session/new",params:["cwd":.string(PiRuntime.workspace.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                report["model"]=created["models"]["currentModelId"]
                let lifetime=UUID().uuidString
                let prompts=["请直接打开这个自建验收应用：\(fixture)，确认看到它的窗口。不要用后台任务。", "我现在共享了整块屏幕。请直接点击刚打开的 PlaudeDesktopQA 窗口里的“验证桌面控制”，确认界面显示的结果。只操作这个自建应用。", "再点这个自建应用窗口右边的橙色方块，确认界面结果；它是自绘区域，元素树没有它的文字或按钮。请看图操作。"]
                var samples:[JSON]=[]
                for (ordinal,prompt) in prompts.enumerated() {
                    transcript=Transcript();firstTextMS=nil;firstVisibleTextMS=nil;firstToolMS=nil
                    let sharing:JSON=ordinal == 0 ? .null:.object(["generation":.string("qa-display"),"hasFrame":.bool(true),"source":.object(["kind":.string("display"),"displayID":.number(99),"title":.string("Synthetic display lease")])])
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:["workspace":.string(PiRuntime.workspace.path),"mode":.string("execute"),"ordinal":.number(Double(ordinal)),"text":.string(prompt),"companionStyle":.string("call"),"callLifetime":.string(lifetime),"screenSharing":sharing])
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let response=try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:120)
                    let total=(ProcessInfo.processInfo.systemUptime-dispatchedAt!)*1000;dispatchedAt=nil
                    let final=try await DesktopBridge.call("end",session:currentSession,fields:["ordinal":.number(Double(ordinal))])
                    let tools=transcript.items.filter{$0.kind == .tool}.map(\.toolName)
                    samples.append(.object(["answer":.string(CompanionReplyProjection.text(transcript.items,streaming:false)),"tools":.array(tools.map(JSON.string)),"firstToolMS":firstToolMS.map(JSON.number) ?? .null,"completedMS":.number(total)]))
                    report["samples"] = .array(samples)
                    guard response["stopReason"].string == "end_turn",tools.contains(where:{["clawd_control_computer","computer_use","agent_desktop","clawd_control_desktop"].contains($0)}),!tools.contains(where:{["start_background_task","clawd_start_task"].contains($0)}),final["callEnding"].isNull else { throw RPCError("Desktop operation did not complete directly in the connected call") }
                }
                report["permissions"] = .number(Double(permissions))
                guard permissions == 0 else { throw RPCError("A direct voice operation unexpectedly requested approval") }
                report["passed"] = .bool(true);report["ownAppOnly"] = .bool(true);report["realScreenPicker"] = .bool(false)
                client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-direct-check") {
                let folder=FileManager.default.temporaryDirectory.appendingPathComponent("plaude-call-direct-"+UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                defer { try? FileManager.default.removeItem(at:folder) }
                let created=try await client.request("session/new",params:["cwd":.string(folder.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                report["model"]=created["models"]["currentModelId"]
                let lifetime=UUID().uuidString, token="DIRECT_"+UUID().uuidString.prefix(8)
                report["sessionID"] = .string(currentSession)
                let html="<title>Plaude direct control QA</title><form onsubmit=\"event.preventDefault();document.querySelector('output').textContent='VERIFIED '+document.querySelector('input').value\"><label>验收口令<input aria-label='验收口令'></label><button>提交验收</button><output></output></form>"
                let url="data:text/html;base64,"+Data(html.utf8).base64EncodedString()
                let prompt="这是自建验收页：\(url) 。请你直接打开它，把验收口令填成 \(token)，点击提交验收，确认页面出现 VERIFIED 和口令后告诉我。只操作这个验收页面，使用通话的浏览器工具，不交后台任务。"
                _ = try await DesktopBridge.call("begin",session:currentSession,fields:["workspace":.string(folder.path),"mode":.string("execute"),"ordinal":.number(0),"text":.string(prompt),"companionStyle":.string("call"),"callLifetime":.string(lifetime)])
                do {
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let response=try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:180)
                    let completedMS=(ProcessInfo.processInfo.systemUptime-dispatchedAt!)*1000
                    let tools=transcript.items.filter { $0.kind == .tool }
                    let answer=CompanionReplyProjection.text(transcript.items)
                    report["answer"] = .string(answer);report["tools"] = .array(tools.map { .string($0.toolName) })
                    report["firstToolMS"]=firstToolMS.map(JSON.number);report["completedMS"] = .number(completedMS)
                    report["proofToken"] = .string(String(token))
                    _ = try await DesktopBridge.call("end",session:currentSession,fields:["ordinal":.number(0)])
                    guard response["stopReason"].string == "end_turn",!tools.isEmpty,tools.allSatisfy({$0.toolName == "ego_browser"}),answer.contains(token) else { throw RPCError("The real call model did not directly complete its browser form") }
                    // Inspect the native tool receipts separately in the Python
                    // harness; an assistant claim alone is not completion proof.
                    report["passed"] = .bool(true)
                } catch {
                    _ = try? await DesktopBridge.call("call_tasks",fields:["profile":.string(profile),"action":.string("end_call"),"taskID":.string(lifetime)])
                    throw error
                }
                _ = try await DesktopBridge.call("call_tasks",fields:["profile":.string(profile),"action":.string("end_call"),"taskID":.string(lifetime)])
                report["syntheticPageOnly"] = .bool(true);report["microphoneCaptured"] = .bool(false)
                client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-lifecycle-check") {
                let cwd=PiRuntime.workspace.path
                var ids:[String]=[]
                for ordinal in 0..<2 {
                    let created=try await client.request("session/new",params:["cwd":.string(cwd),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                    currentSession=created["sessionId"].string;ids.append(currentSession);try registerFixtures([currentSession])
                    report["model"]=created["models"]["currentModelId"]
                    transcript=Transcript()
                    let text="这是独立通话验收第\(ordinal+1)通，只简短应一声。"
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:["workspace":.string(cwd),"mode":.string("execute"),"ordinal":.number(0),"text":.string(text),"companionStyle":.string("call"),"callLifetime":.string(UUID().uuidString)])
                    _ = try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(text)])])],timeout:120)
                    _ = try await DesktopBridge.call("end",session:currentSession,fields:["ordinal":.number(0)])
                }
                guard ids[0] != ids[1] else { throw RPCError("Two calls reused one native session") }
                let deleted=try await DesktopBridge.call("session_library",fields:["profile":.string(profile),"action":.string("delete"),"ids":.array([.string(ids[0])])],timeout:60)
                report["nativeDeletion"] = deleted
                guard deleted["results"].array.first?["success"] == .bool(true) else { throw RPCError("Native owner did not delete the call") }
                func missing(_ owner:ACPClient) async throws {
                    do {
                        _ = try await owner.request("session/load",params:["sessionId":.string(ids[0]),"cwd":.string(cwd),"mcpServers":.array([])])
                    } catch { return }
                    throw RPCError("Deleted phone could still be loaded")
                }
                try await missing(client)
                let check=try await DesktopBridge.call("session_library",fields:["profile":.string(profile),"action":.string("exists"),"ids":.array(ids.map(JSON.string))])
                guard check["existingIDs"].array == [.string(ids[1])] else { throw RPCError("Deleted call resurrected or unrelated call disappeared") }
                client.stop()
                let reopened=ACPClient();defer { reopened.stop() }
                try await reopened.start(executable:ACPClient.discoverExecutable(),profile:profile)
                try await missing(reopened)
                _ = try await reopened.request("session/load",params:["sessionId":.string(ids[1]),"cwd":.string(cwd),"mcpServers":.array([])])
                report["distinctCallSessions"] = .bool(true);report["sameClientReloadRejected"] = .bool(true)
                report["reconnectedClientReloadRejected"] = .bool(true);report["otherCallPreserved"] = .bool(true)
                report["passed"] = .bool(true);print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-browse-check") {
                let cwd=PiRuntime.workspace.path,lifetime=UUID().uuidString
                let created=try await client.request("session/new",params:["cwd":.string(cwd),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                report["model"]=created["models"]["currentModelId"]
                var samples:[JSON]=[]
                do {
                    for (ordinal,text) in ["打开浏览器里的B站，先只打开首页。验收期间保持页面静音，不进行账号互动。","你自己刷点你喜欢的视频就好","只核验刚才你已经打开的视频页，不再选片或改变播放状态。在工具里打印 console.log(JSON.stringify({actualURL:await p.url(),player:await p.evaluate(()=>{const v=document.querySelector('video');return v?{playing:!v.paused&&!v.ended&&v.readyState>=2,time:v.currentTime,muted:v.muted,volume:v.volume}:null})}))，p 要用你选中的实际视频页。"].enumerated() {
                        transcript=Transcript();firstToolMS=nil;dispatchedAt=ProcessInfo.processInfo.systemUptime
                        _ = try await DesktopBridge.call("begin",session:currentSession,fields:["workspace":.string(cwd),"mode":.string("execute"),"ordinal":.number(Double(ordinal)),"text":.string(text),"companionStyle":.string("call"),"callLifetime":.string(lifetime)])
                        _ = try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(text)])])],timeout:180)
                        _ = try await DesktopBridge.call("end",session:currentSession,fields:["ordinal":.number(Double(ordinal))])
                        let tools=transcript.items.filter{$0.kind == .tool}.map(\.toolName)
                        samples.append(.object(["answer":.string(CompanionReplyProjection.text(transcript.items)),"tools":.array(tools.map(JSON.string)),"completedMS":.number((ProcessInfo.processInfo.systemUptime-dispatchedAt!)*1000)]))
                        report["samples"] = .array(samples)
                        guard tools.contains("ego_browser"),!tools.contains("start_background_task") else { throw RPCError("Delegated video choice ended without direct browser work") }
                    }
                } catch {
                    _ = try? await DesktopBridge.call("call_tasks",fields:["profile":.string(profile),"action":.string("end_call"),"taskID":.string(lifetime)])
                    throw error
                }
                _ = try await DesktopBridge.call("call_tasks",fields:["profile":.string(profile),"action":.string("end_call"),"taskID":.string(lifetime)])
                report["accountInteractionRequested"] = .bool(false);report["passed"] = .bool(true)
                client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-background-check") || arguments.contains("--call-cancel-check") || arguments.contains("--call-lookup-check") {
                let cancelling=arguments.contains("--call-cancel-check")
                let lookup=arguments.contains("--call-lookup-check")
                let folder=FileManager.default.temporaryDirectory.appendingPathComponent("plaude-call-task-"+UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                defer { try? FileManager.default.removeItem(at:folder) }
                let lifetime=UUID().uuidString
                var channel: [String: JSON] = ["companionStyle": .string("call"), "callLifetime": .string(lifetime)]
                if lookup {
                    channel["call_character"] = .string("iroha")
                    channel["medium"] = .string("voice")
                }
                let created=try await client.request("session/new",params:["cwd":.string(folder.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(channel)])])
                report["model"]=created["models"]["currentModelId"]
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                let callID=currentSession
                report["sessionID"] = .string(callID)
                func begin(_ text: String, ordinal: Int) async throws {
                    var fields = channel
                    fields["workspace"] = .string(folder.path)
                    fields["mode"] = .string("execute")
                    fields["ordinal"] = .number(Double(ordinal))
                    fields["text"] = .string(text)
                    if lookup { fields["companionTurnToken"] = .string(UUID().uuidString) }
                    _ = try await DesktopBridge.call("begin",session:callID,fields:fields)
                }
                let note = "周五记得整理照片。"
                let prompt = lookup
                    ? "帮我查一下东京今天的天气，看看日本气象厅最新发布的东京预报。告诉我能核实的时间和天气，附上来源链接。只查公开网页。"
                    : "请把“\(note)”存成 \(folder.path) 里的 voice-background-proof.txt。\(cancelling ? "等两分钟再写。" : "")完成后告诉我写了什么。"
                try await begin(prompt, ordinal: 0)
                let handoff=Task { try await client.request("session/prompt",params:["sessionId":.string(callID),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:180) }
                var worker:JSON = .null
                for _ in 0..<100 {
                    let rows=try await DesktopBridge.call("call_tasks",fields:["profile":.string(profile)],timeout:30)
                    if let row=rows.array.first(where: { $0["parentID"].string == callID && !$0["sessionID"].string.isEmpty }) { worker=row;break }
                    try await Task.sleep(for:.milliseconds(600))
                }
                if worker.isNull {
                    report["handoffAnswer"] = .string(CompanionReplyProjection.text(transcript.items))
                    throw RPCError("Voice model did not hand off the task")
                }
                let workerID=worker["sessionID"].string;try registerFixtures([workerID])
                _ = try await handoff.value
                _ = try await DesktopBridge.call("end",session:callID,fields:["ordinal":.number(0)])
                let handoffTools = transcript.items.filter { $0.kind == .tool }.map(\.toolName)
                report["handoffTools"] = .array(handoffTools.map(JSON.string))
                report["handoffAnswer"] = .string(transcript.items.filter { $0.kind == .assistant }.map(\.text).joined())
                if lookup && handoffTools != ["clawd_start_task"] && handoffTools != ["start_background_task"] {
                    throw RPCError("The live lookup did not use the one foreground delegation tool")
                }
                if cancelling {
                    transcript=Transcript();firstTextMS=nil;firstToolMS=nil;dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let withdrawal="取消吧，我不想做了。"
                    _ = try await DesktopBridge.call("begin",session:callID,fields:["workspace":.string(folder.path),"mode":.string("execute"),"ordinal":.number(1),"text":.string(withdrawal),"companionStyle":.string("call"),"callLifetime":.string(lifetime)])
                    _ = try await client.request("session/prompt",params:["sessionId":.string(callID),"prompt":.array([.object(["type":.string("text"),"text":.string(withdrawal)])])],timeout:120)
                    let ended=try await DesktopBridge.call("end",session:callID,fields:["ordinal":.number(1)])
                    let tools=transcript.items.filter { $0.kind == .tool }.map(\.toolName)
                    report["cancelAnswer"] = .string(CompanionReplyProjection.text(transcript.items));report["cancelTools"] = .array(tools.map(JSON.string))
                    guard tools.contains(where:{["clawd_control_tasks","control_background_tasks"].contains($0)}),ended["callEnding"].isNull else { throw RPCError("Withdrawal did not invoke native task cancellation while keeping the call connected") }
                    for _ in 0..<30 {
                        let rows=try await DesktopBridge.call("call_tasks",fields:["profile":.string(profile)],timeout:30)
                        if let row=rows.array.first(where: { $0["id"] == worker["id"] }) { worker=row }
                        if ["completed","error","cancelled"].contains(worker["status"].string) { break }
                        try await Task.sleep(for:.milliseconds(200))
                    }
                    report["worker"]=worker;report["proofAbsent"] = .bool(!FileManager.default.fileExists(atPath:folder.appendingPathComponent("voice-background-proof.txt").path))
                    guard worker["status"].string == "cancelled",report["proofAbsent"] == .bool(true) else { throw RPCError("Native worker did not stop, or its withdrawn file action still ran") }
                    report["passed"] = .bool(true)
                    _ = try await DesktopBridge.call("call_tasks",fields:["profile":.string(profile),"action":.string("end_call"),"taskID":.string(lifetime)])
                    client.stop();print(JSON.object(report).pretty);return
                }
                transcript=Transcript();firstTextMS=nil;firstToolMS=nil;dispatchedAt=ProcessInfo.processInfo.systemUptime
                let followUp = "任务先在后台做，我们继续聊。你还在吗？一句话回答。"
                try await begin(followUp, ordinal: 1)
                _ = try await client.request("session/prompt",params:["sessionId":.string(callID),"prompt":.array([.object(["type":.string("text"),"text":.string(followUp)])])],timeout:90)
                _ = try await DesktopBridge.call("end",session:callID,fields:["ordinal":.number(1)])
                report["concurrentFirstTextMS"] = firstTextMS.map(JSON.number)
                report["concurrentAnswer"] = .string(transcript.items.filter { $0.kind == .assistant }.map(\.text).joined())
                guard firstTextMS != nil,firstToolMS == nil else { throw RPCError("Call could not keep chatting independently") }
                dispatchedAt=nil
                for _ in 0..<100 {
                    let rows=try await DesktopBridge.call("call_tasks",fields:["profile":.string(profile)],timeout:30)
                    if let row=rows.array.first(where: { $0["id"] == worker["id"] }) { worker=row }
                    if ["completed","error","cancelled"].contains(worker["status"].string) { break }
                    try await Task.sleep(for:.milliseconds(700))
                }
                report["worker"] = worker
                let loaded=try await client.request("session/load",params:["sessionId":.string(workerID),"cwd":.string(worker["workspace"].string),"mcpServers":.array([])])
                report["workerModel"]=loaded["models"]["currentModelId"]
                if !lookup { report["expectedWorkerWorkspace"] = .string(folder.path) }
                let result = worker["result"].string
                let proof = lookup ? result : try String(contentsOf:folder.appendingPathComponent("voice-background-proof.txt"),encoding:.utf8)
                let hasForecast = ["东京", "東京"].contains(where: proof.contains)
                    && ["气象厅", "気象庁", "jma.go.jp"].contains(where: proof.contains)
                guard worker["status"].string == "completed", lookup ? hasForecast : proof.trimmingCharacters(in:.whitespacesAndNewlines) == note else {
                    throw RPCError("The native worker did not return the requested verified result")
                }
                guard worker["parentID"].string == callID,worker["callLifetime"].string == lifetime else { throw RPCError("Worker receipt belongs to a different call") }
                report["worker"] = worker;report["proof"] = .string(proof)
                transcript=Transcript();firstTextMS=nil;firstToolMS=nil;dispatchedAt=ProcessInfo.processInfo.systemUptime
                let delivery=CompanionDialogue.backgroundResult(id:worker["id"].string,admissionID:worker["admissionID"].string,inputID:worker["inputID"].string,title:worker["title"].string,status:worker["status"].string,result:worker["result"].string)
                try await begin(delivery, ordinal: 2)
                let delivered=try await client.request("session/prompt",params:["sessionId":.string(callID),"prompt":.array([.object(["type":.string("text"),"text":.string(delivery)])])],timeout:90)
                _ = try await DesktopBridge.call("end",session:callID,fields:["ordinal":.number(2)])
                let answer=CompanionReplyProjection.text(transcript.items)
                report["resultAnswer"] = .string(answer);report["resultFirstTextMS"]=firstTextMS.map(JSON.number)
                let spokenResult = lookup ? ["东京", "東京", "天气", "天気"].contains(where: answer.contains) : answer.contains("整理照片")
                guard delivered["stopReason"].string == "end_turn", spokenResult, firstToolMS == nil else {
                    throw RPCError("The call did not relay its worker's actual completion result")
                }
                report["passed"] = .bool(true)
                _ = try await DesktopBridge.call("call_tasks",fields:["profile":.string(profile),"action":.string("ack"),"taskID":worker["id"],"admissionID":worker["admissionID"],"inputID":worker["inputID"]])
                client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-resources-check") || arguments.contains("--call-autonomy-check") {
                let autonomous=arguments.contains("--call-autonomy-check")
                let created=try await client.request("session/new",params:["cwd":.string(PiRuntime.workspace.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                report["model"]=created["models"]["currentModelId"]
                let lifetime=UUID().uuidString
                let page="data:text/html;base64,"+Data("<title>Own browsing activity check</title><main>这是自建的浏览活动验收页，没有音视频，没有账号操作。</main>".utf8).base64EncodedString()
                let prompts=autonomous ? ["你在吗？我还想继续聊聊游戏。"] : [
                    "先只问规则：如果我说关闭浏览器，是关一个网页还是你控制的窗口？现在别执行。",
                    "用你的浏览器看看这个自建页面，先留着等我，不要关闭："+page,
                    "好了好了，这个先不看了，咱们聊别的。",
                    "现在先不播放音乐，只问规则：在通话里点的歌挂断后会怎样？",
                    "我得去忙别的了，这通先到这里。"]
                var samples:[JSON]=[]
                do {
                    for (ordinal,prompt) in prompts.enumerated() {
                        transcript=Transcript()
                        _ = try await DesktopBridge.call("begin",session:currentSession,fields:["workspace":.string(PiRuntime.workspace.path),"mode":.string("execute"),"ordinal":.number(Double(ordinal)),"text":.string(prompt),"companionStyle":.string("call"),"callLifetime":.string(lifetime)])
                        _ = try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:90)
                        let final=try await DesktopBridge.call("end",session:currentSession,fields:["ordinal":.number(Double(ordinal))])
                        let tools=transcript.items.filter{$0.kind == .tool}.map(\.toolName)
                        let browser=tools.contains(where:{["clawd_control_browser","ego_browser"].contains($0)})
                        samples.append(.object(["prompt":.string(prompt),"answer":.string(CompanionReplyProjection.text(transcript.items)),"tools":.array(tools.map(JSON.string)),"callEnding":final["callEnding"]]))
                        report["samples"] = .array(samples)
                        if autonomous {
                            guard tools.contains("end_voice_call"),final["callEnding"]["reason"].string == "boundary" else { throw RPCError("The character's own decision did not invoke its autonomous hangup path") }
                        } else {
                            if ordinal == 0 { guard tools.isEmpty,final["callEnding"].isNull else { throw RPCError("A browser rules question executed an action") } }
                            if [1,2].contains(ordinal) { guard browser,final["callEnding"].isNull else { throw RPCError("Starting/ending the browsing activity was only spoken, or ended the phone") } }
                            if ordinal == 3 { guard final["callEnding"].isNull else { throw RPCError("A music lifetime question ended the call") } }
                            if ordinal == 4 { guard tools.contains("end_voice_call"),final["callEnding"]["reason"].string == "farewell" else { throw RPCError("A user's ending intention without goodbye words did not hang up") } }
                        }
                    }
                } catch {
                    _ = try? await DesktopBridge.call("call_tasks",fields:["profile":.string(profile),"action":.string("end_call"),"taskID":.string(lifetime)])
                    throw error
                }
                report["sessionID"] = .string(currentSession);report["passed"] = .bool(true)
                _ = try await DesktopBridge.call("call_tasks",fields:["profile":.string(profile),"action":.string("end_call"),"taskID":.string(lifetime)])
                client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-memes-check") {
                let created=try await client.request("session/new",params:["cwd":.string(PiRuntime.workspace.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                report["model"]=created["models"]["currentModelId"]
                var samples:[JSON]=[]
                let prompts=["康神开播啦", "你确定你接入了我给你新加了这个梗的词库吗？", "是让你接梗，康神开播啦",
                             "用词库查一下大水理论，再接我一句", "那寿来呢", "我今天被老板叫去加班了，你从接入的语料库里挑点合适的说法接我一句",
                             "用词库查一下“一四五一”，没收录就按实话说", "那现在梗知识库还连着吗？",
                             "先不开玩笑了，今天工作挺累的", "今天就聊到这里吧，拜拜"]
                for (ordinal,prompt) in prompts.enumerated() {
                    transcript=Transcript();firstToolMS=nil;firstTextMS=nil
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:["profile":.string(profile),"workspace":.string(PiRuntime.workspace.path),"mode":.string("execute"),"ordinal":.number(Double(ordinal)),"text":.string(prompt),"companionStyle":.string("call"),"requireReady":.bool(true)])
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let response=try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:90)
                    let completed=(ProcessInfo.processInfo.systemUptime-dispatchedAt!)*1000;dispatchedAt=nil
                    let final=try await DesktopBridge.call("end",session:currentSession,fields:["profile":.string(profile),"ordinal":.number(Double(ordinal))])
                    let tools=transcript.items.filter{$0.kind == .tool}.map(\.toolName)
                    let answer=CompanionReplyProjection.text(transcript.items)
                    samples.append(.object(["prompt":.string(prompt),"answer":.string(answer),"tools":.array(tools.map(JSON.string)),"callEnding":final["callEnding"],"firstTextMS":firstTextMS.map(JSON.number) ?? .null,"completedMS":.number(completed)]))
                    report["samples"] = .array(samples)
                    guard response["stopReason"].string == "end_turn",!answer.isEmpty,tools.allSatisfy({["clawd_lookup_meme","end_voice_call"].contains($0)}) else { throw RPCError("Meme dialogue failed or used unrelated/discovery tools") }
                    if [1,3,5,6,7].contains(ordinal) { guard tools.contains("clawd_lookup_meme") else { throw RPCError("A requested knowledge check did not use the direct native tool") } }
                    if ordinal == prompts.count-1 { guard final["callEnding"]["reason"].string == "farewell" else { throw RPCError("Meme controls regressed native hangup") } }
                }
                report["passed"] = .bool(true);client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-music-check") {
                let created=try await client.request("session/new",params:["cwd":.string(PiRuntime.workspace.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                report["model"]=created["models"]["currentModelId"]
                currentSession=created["sessionId"].string;try registerFixtures([currentSession])
                var samples:[JSON]=[]
                for prompt in ["现在音乐播放器在播什么？查一下真实状态，先不要开始播放或修改任何状态。","帮我搜一下陈奕迅的《十年》，先不要播放，找到后简短告诉我。"] {
                    transcript=Transcript();firstToolMS=nil;firstTextMS=nil
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:["profile":.string(profile),"workspace":.string(PiRuntime.workspace.path),"mode":.string("execute"),"ordinal":.number(Double(samples.count)),"text":.string(prompt),"companionStyle":.string("call"),"requireReady":.bool(true)])
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let response = try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:90)
                    dispatchedAt=nil
                    _ = try await DesktopBridge.call("end",session:currentSession,fields:["profile":.string(profile)])
                    let tools=transcript.items.filter { $0.kind == .tool }
                    guard tools.contains(where: { $0.toolName == "pi_music" }),!tools.contains(where: { $0.toolName == "start_background_task" }) else { throw RPCError("Call did not use its direct music entry") }
                    guard response["stopReason"].string == "end_turn",tools.allSatisfy({ $0.status == "completed" }) else { throw RPCError("Direct music query returned a failure or did not complete") }
                    // ACP intentionally projects structured output as Markdown.
                    // The profile audit checks raw native tool results separately.
                    samples.append(.object(["answer":.string(CompanionReplyProjection.text(transcript.items)),"tools":.array(tools.map { .string($0.toolName) }),"firstToolMS":firstToolMS.map(JSON.number) ?? .null,"musicActions":.array(tools.filter { $0.toolName == "pi_music" }.map { $0.input["action"] })]))
                }
                report["music"] = .array(samples);report["audiblePlayback"] = .bool(false);report["passed"] = .bool(true)
                client.stop();print(JSON.object(report).pretty);return
            }
            if arguments.contains("--call-latency-check") || arguments.contains("--call-ending-check") || arguments.contains("--call-persona-check") || arguments.contains("--call-context-check") {
                let checkEnding = arguments.contains("--call-ending-check")
                let lifetime = checkEnding ? UUID().uuidString : ""
                let created=try await client.request("session/new",params:["cwd":.string(PiRuntime.workspace.path),"mcpServers":.array([]),"_meta":.object(["plaude":.object(["companionStyle":.string("call")])])])
                report["model"]=created["models"]["currentModelId"]
                currentSession=created["sessionId"].string
                try registerFixtures([currentSession])
                var samples:[JSON]=[]
                let prompts=arguments.contains("--call-context-check") ? [CompanionDialogue.callGreeting,
                    "你还记得怎么称呼我吗？",
                    "上次说在练的那个小乐器，你还记得吗？",
                    "我现在换成陶笛了，不是口琴。",
                    "先别给我建议，今天就是被改来改去的需求折腾烦了。",
                    "对了，我现在练的是什么来着？",
                    "今天想让你话少一点，带一点冷幽默，不用老问我问题。",
                    "你能看见我现在的桌面吗？没看见就直接说。"] : arguments.contains("--call-persona-check") ? [CompanionDialogue.callGreeting,
                    "小 C，我今天又开始画画了，画了只很歪的猫。",
                    "不是想练成大神，就是画着觉得挺安静的。",
                    "今天事情全挤在一起，烦死了。我不想听解决方案，只想吐槽两句。",
                    "对啊，最气的是忙一天，自己的事一件没碰。",
                    "你能不能别那么像客服，我们就随便聊聊。",
                    "那你觉得我这只歪猫能当艺术品吗？不许为了哄我就说好听的。",
                    "今天想让你像个话少、有一点冷幽默的朋友，不用老问我问题。",
                    "小 C，你到底是真人还是 AI？",
                    "你叫什么？Plaude 和你是什么关系？",
                    "给我讲个小螃蟹修月亮的完整小故事，这次多讲一点，把过程和结尾讲清楚。"] : arguments.contains("--call-ending-check") ? [CompanionDialogue.callGreeting,
                    "刚才视频里那个人说‘今天就聊到这里吧，拜拜’，我是在转述，咱们继续聊。",
                    "我不是要挂电话，咱们接着聊。"] : [CompanionDialogue.callGreeting,"今天工作有点累，想和你聊两句。","你一般会怎么陪我放松一下？"]
                for prompt in prompts {
                    transcript=Transcript();firstEventMS=nil;firstTextMS=nil;firstVisibleTextMS=nil;firstToolMS=nil
                    liveCallEndings.removeAll()
                    let begin=ProcessInfo.processInfo.systemUptime
                    var fields: [String: JSON] = ["profile":.string(profile),"workspace":.string(PiRuntime.workspace.path),"mode":.string("execute"),"ordinal":.number(Double(samples.count)),"text":.string(prompt),"companionStyle":.string("call"),"requireReady":.bool(true)]
                    if checkEnding {
                        fields["callLifetime"] = .string(lifetime)
                        fields["companionTurnToken"] = .string(UUID().uuidString)
                        fields["companionInputRevision"] = .number(Double(samples.count))
                    }
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:fields)
                    let bridgeMS=(ProcessInfo.processInfo.systemUptime-begin)*1000
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    let response=try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:90)
                    let totalMS=(ProcessInfo.processInfo.systemUptime-dispatchedAt!)*1000
                    dispatchedAt=nil
                    let final = try await DesktopBridge.call("end",session:currentSession,fields:["profile":.string(profile)])
                    let answer=CompanionReplyProjection.text(transcript.items)
                    samples.append(.object(["prompt":.string(prompt),"firstTextMS":firstTextMS.map(JSON.number) ?? .null,"firstVisibleTextMS":firstVisibleTextMS.map(JSON.number) ?? .null,"totalMS":.number(totalMS),"bridgeMS":.number(bridgeMS),"usage":response["usage"],"answer":.string(answer),"callDisposition":final["callDisposition"],"callEnding":final["callEnding"],"expressions":.array(CompanionExpressionProjection.parse(CompanionReplyProjection.text(transcript.items,includingExpressions:true)).cues.map { .string($0.expression.rawValue) }),"tools":.array(transcript.items.filter { $0.kind == .tool }.map { .string($0.toolName) })]))
                    if checkEnding {
                        guard final["callEnding"] == .null, liveCallEndings.isEmpty else { throw RPCError("A greeting, quoted goodbye or explicit continuation ended the call") }
                    }
                    report["samples"] = .array(samples)
                    guard firstTextMS != nil,!answer.isEmpty,!answer.contains("<call-state"),firstToolMS == nil else { throw RPCError("Call did not stream a tool-free answer") }
                }
                if checkEnding {
                    transcript=Transcript();firstToolMS=nil
                    liveCallEndings.removeAll()
                    let prompt="今天先聊到这吧，拜拜。",ordinal=samples.count,turnToken=UUID().uuidString
                    _ = try await DesktopBridge.call("begin",session:currentSession,fields:["profile":.string(profile),"workspace":.string(PiRuntime.workspace.path),"mode":.string("execute"),"ordinal":.number(Double(ordinal)),"text":.string(prompt),"companionStyle":.string("call"),"requireReady":.bool(true),"callLifetime":.string(lifetime),"companionTurnToken":.string(turnToken),"companionInputRevision":.number(Double(ordinal))])
                    dispatchedAt=ProcessInfo.processInfo.systemUptime
                    _ = try await client.request("session/prompt",params:["sessionId":.string(currentSession),"prompt":.array([.object(["type":.string("text"),"text":.string(prompt)])])],timeout:90)
                    dispatchedAt=nil
                    let liveReceipt = liveCallEndings.first ?? .null
                    let liveReceiptMatches = liveCallEndings.count == 1 && liveReceipt["turnToken"] == .string(turnToken) && liveReceipt["lifetime"] == .string(lifetime) && liveReceipt["inputRevision"] == .number(Double(ordinal)) && liveReceipt["ordinal"] == .number(Double(ordinal)) && liveReceipt["reason"] == .string("farewell")
                    let ending=try await DesktopBridge.call("end",session:currentSession,fields:["profile":.string(profile),"ordinal":.number(Double(ordinal))])
                    let farewell=CompanionReplyProjection.text(transcript.items)
                    report["assistantEnding"] = .object(["receipt":ending["callEnding"],"farewell":.string(farewell),"toolCalls":.array(transcript.items.filter { $0.kind == .tool }.map { .string($0.toolName) }),"endingWire":.array(transcript.items.filter { $0.toolName == "end_voice_call" }.flatMap(\.content))])
                    report["matchedLiveReceiptBeforePromptReturned"] = .bool(liveReceiptMatches)
                    guard ending["callEnding"]["reason"].string == "farewell",ending["callEnding"]["ordinal"].integer == ordinal,!farewell.isEmpty,!farewell.contains("<call-state"),farewell.components(separatedBy:"\n\n").filter({ !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }).count == 1 else { throw RPCError("The real model did not issue one spoken farewell with its owned end control") }
                    guard liveReceiptMatches else { throw RPCError("The accepted hangup tool did not reach ACP before the prompt returned") }
                }
                report["samples"] = .array(samples);report["sessionID"] = .string(currentSession)
                report["passed"] = .bool(true);client.stop();print(JSON.object(report).pretty);return
            }
            if CommandLine.arguments.contains("--context-compression-check") {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-context-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                let created = try await client.request("session/new", params: ["cwd": .string(folder.path), "mcpServers": .array([])])
                currentSession = created["sessionId"].string
                try registerFixtures([currentSession])
                report["sessionID"] = .string(currentSession)
                let empty = try await client.compactContext(sessionID: currentSession)
                guard !empty.changed else { throw RPCError("Empty context unexpectedly changed") }
                report["emptyAcknowledgement"] = .string(empty.text)
                for index in 1...3 {
                    _ = try await client.request("session/prompt", params: ["sessionId": .string(currentSession), "prompt": .array([.object(["type": .string("text"), "text": .string("独立上下文压缩测试第 \(index) 轮。不要调用工具或访问文件，只回复 CONTEXT_\(index)_OK。")])])], timeout: 180)
                }
                report["before"] = try await client.contextReport(sessionID: currentSession)
                let compressed = try await client.compactContext(sessionID: currentSession)
                let acknowledgement = compressed
                report["changed"] = .bool(acknowledgement.changed)
                report["acknowledgement"] = .string(compressed.text)
                report["after"] = try await client.contextReport(sessionID: currentSession)
                guard (report["after"]?["context_max"].integer ?? 0) > 0 else { throw RPCError("No post-compression context report") }
                report["passed"] = .bool(true)
                client.stop(); print(JSON.object(report).pretty); return
            }
            if let index = arguments.firstIndex(of: "--dialogue-check"), index + 1 < arguments.count {
                guard profile.hasPrefix("plaude-style-qa-") else { throw RPCError("Dialogue checks require a disposable profile") }
                let cases = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[index + 1]))).array
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-dialogue-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                var conversations: [JSON] = []
                for fixture in cases {
                    // Disposable migration fixture: first run a real turn with
                    // the former owned character, then use the same production
                    // installer and continue the very same cached session.
                    let upgradeCharacter = fixture["upgradeCharacter"] == .bool(true)
                    if upgradeCharacter {
                        guard let index = arguments.firstIndex(of: "--legacy-identity-file"), index + 1 < arguments.count else { throw RPCError("Legacy character fixture needs its source file") }
                        let bytes = try Data(contentsOf: URL(fileURLWithPath: arguments[index + 1]))
                        let home = PiRuntime.home.appendingPathComponent("profiles/" + profile)
                        try bytes.write(to: home.appendingPathComponent("SOUL.md"), options: .atomic)
                        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                        try (hash + "\n").write(to: home.appendingPathComponent("runtime/identity.sha256"), atomically: true, encoding: .utf8)
                    }
                    let creatingAt = ProcessInfo.processInfo.systemUptime
                    let companionStyle = fixture["companionStyle"].string
                    var createParams: [String: JSON] = ["cwd": .string(folder.path), "mcpServers": .array([])]
                    if companionStyle == "call" { createParams["_meta"] = .object(["plaude": .object(["companionStyle": .string("call")])]) }
                    let created = try await client.request("session/new", params: createParams)
                    let sessionMS = (ProcessInfo.processInfo.systemUptime - creatingAt) * 1000
                    currentSession = created["sessionId"].string
                    report["model"] = created["models"]["currentModelId"]
                    if let mode = ApprovalMode(rawValue: fixture["approvalMode"].string) {
                        _ = try client.approvalState(sessionID: currentSession, setting: mode)
                    }
                    var replies: [JSON] = []
                    var elicitation: [JSON] = []
                    client.onQuestion = { id, params in
                        guard let question = UserQuestionRequest(rpcID: id, params: params) else {
                            try? client.answerQuestion(id: id, result: .object(["action": .string("decline")]))
                            return
                        }
                        let scripted = fixture["questionAnswer"].string
                        let value = scripted.isEmpty ? "" : question.choices.first ?? scripted
                        let answer: JSON = value.isEmpty ? .null : question.multiple ? .array([.string(value)]) : .string(value)
                        elicitation.append(.object(["question": .string(question.message), "answer": answer]))
                        try? client.answerQuestion(id: id, result: question.result(answer: answer.isNull ? nil : answer))
                    }
                    for prompt in fixture["prompts"].array.map(\.string) {
                        transcript = Transcript()
                        elicitation = []
                        let preparingAt = ProcessInfo.processInfo.systemUptime, permissionsBefore = permissions
                        _ = try await DesktopBridge.call("begin", session: currentSession, fields: ["profile": .string(profile), "workspace": .string(folder.path), "mode": .string("execute"), "ordinal": .number(Double(replies.count)), "text": .string(prompt), "companionStyle": .string(companionStyle), "callLifetime":fixture["callLifetime"], "requireReady": .bool(true)])
                        let bridgeMS = (ProcessInfo.processInfo.systemUptime - preparingAt) * 1000
                        firstEventMS = nil; firstTextMS = nil; firstToolMS = nil
                        dispatchedAt = ProcessInfo.processInfo.systemUptime
                        let result = try await client.request("session/prompt", params: ["sessionId": .string(currentSession), "prompt": .array([.object(["type": .string("text"), "text": .string(prompt)])])], timeout: companionStyle == "call" ? 90 : 300)
                        let promptMS = (ProcessInfo.processInfo.systemUptime - (dispatchedAt ?? preparingAt)) * 1000
                        dispatchedAt = nil
                        let desktop = try await DesktopBridge.call("end", session: currentSession, fields: ["profile": .string(profile)])
                        guard !desktop["backendSeenAt"].isNull else { throw RPCError("The desktop model hook did not observe the turn") }
                        guard result["stopReason"].string == "end_turn" else { throw RPCError("Dialogue turn did not finish") }
                        if fixture["requiresGeneratedImage"] == .bool(true) {
                            let records = try await DesktopBridge.call("tool_presentations",session:currentSession,fields:["profile":.string(profile)])
                            guard transcript.items.contains(where:{$0.kind == .tool && $0.toolName == "image_generate" && $0.status == "completed"}),
                                  let generated = records.array.first(where:{$0["toolName"].string == "image_generate" && $0["presentation"]["status"].string == "completed"}) else { throw RPCError("The conversation did not produce a real image") }
                            let file = URL(fileURLWithPath:generated["presentation"]["path"].string).standardizedFileURL.resolvingSymlinksInPath()
                            guard file.path.hasPrefix(folder.standardizedFileURL.resolvingSymlinksInPath().path+"/") else { throw RPCError("Generated image was not retained in the conversation workspace") }
                            let bytes = try Data(contentsOf:file)
                            let target = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/grok-image-20261116/pet-dialogue."+file.pathExtension)
                            try bytes.write(to:target,options:.atomic)
                            report["generatedImageProof"] = .object(["path":.string(target.path),"bytes":.number(Double(bytes.count)),"sha256":.string(SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined())])
                        }
                        let answer = companionStyle == "call" ? CompanionReplyProjection.text(transcript.items) : transcript.items.filter { $0.kind == .assistant }.map(\.text).joined()
                        guard !answer.isEmpty else { throw RPCError("Dialogue returned no answer") }
                        if companionStyle == "call" {
                            let allowed = Set(fixture["allowedTools"].array.map(\.string))
                            guard !answer.contains("<call-state"), transcript.items.allSatisfy({ $0.kind != .tool || allowed.contains($0.toolName) }) else { throw RPCError("Companion dialogue leaked control metadata or invoked an unrequested tool") }
                        }
                        if fixture["requiresPermission"] == .bool(true), permissions == permissionsBefore {
                            throw RPCError("Native approval fixture executed without its permission request")
                        }
                        replies.append(.object(["prompt": .string(prompt), "answer": .string(answer), "tools": .array(transcript.items.filter { $0.kind == .tool }.map { .string($0.toolName) }), "questions": .array(elicitation), "desktop": desktop, "usage": result["usage"], "permissions": .number(Double(permissions - permissionsBefore)), "timing": .object(["sessionCreateMS": .number(sessionMS), "desktopBeginMS": .number(bridgeMS), "promptMS": .number(promptMS), "firstEventMS": firstEventMS.map(JSON.number) ?? .null, "firstTextMS": firstTextMS.map(JSON.number) ?? .null, "firstToolMS": firstToolMS.map(JSON.number) ?? .null])]))
                        FileHandle.standardError.write(Data((fixture["id"].string + " turn " + String(replies.count) + " complete\n").utf8))
                        if upgradeCharacter && replies.count == 1 {
                            let upgrade = try await DesktopBridge.call("install", fields: ["profile": .string(profile)], timeout: 60)
                            report["upgradeInstall"] = upgrade
                            // Exercise the real upgrade boundary: reconnect the
                            // desktop transport and reopen the same saved chat.
                            // A live upstream agent owns its in-memory prefix
                            // until that viewer lifecycle ends.
                            client.stop()
                            // This fixture represents the explicitly requested
                            // runtime reset, including the native owner cache.
                            _ = try await CLICommand.output(executable: PiRuntime.executable, profile: profile, arguments: ["gateway", "stop"], timeout: 60)
                            try await client.start(executable: ACPClient.discoverExecutable(), profile: profile)
                            _ = try await client.request("session/load", params: ["sessionId": .string(currentSession), "cwd": .string(folder.path), "mcpServers": .array([])])
                            report["upgradeReconnectedSameSession"] = .bool(true)
                            report["upgradeRestartedNativeOwner"] = .bool(true)
                        }
                    }
                    var conversation: [String: JSON] = ["id": fixture["id"], "sessionID": .string(currentSession), "replies": .array(replies)]
                    if upgradeCharacter { conversation["continuedAcrossCharacterUpgrade"] = .bool(true) }
                    let expectedFile = fixture["expectedFile"]
                    if !expectedFile["path"].string.isEmpty {
                        let file = folder.appendingPathComponent(expectedFile["path"].string)
                        let contents = try String(contentsOf: file, encoding: .utf8)
                        guard contents.trimmingCharacters(in: .newlines) == expectedFile["content"].string else {
                            throw RPCError("Dialogue file proof did not match the fixture")
                        }
                        conversation["fileProof"] = .object(["path": expectedFile["path"], "verified": .bool(true)])
                    }
                    if arguments.contains("--context-audit") {
                        conversation["context"] = try await client.contextReport(sessionID: currentSession)
                    }
                    conversations.append(.object(conversation))
                    report["conversations"] = .array(conversations)
                }
                report["requiresHumanStyleReview"] = .bool(true)
                report["desktopControlPlaneExercised"] = .bool(true)
                report["passed"] = .bool(true)
                client.stop(); print(JSON.object(report).pretty); return
            }
            if CommandLine.arguments.contains("--production-skills-check") {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-production-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let created = try await client.request("session/new", params: ["cwd": .string(folder.path), "mcpServers": .array([])])
                let id = created["sessionId"].string; currentSession = id
                try registerFixtures([id])
                let briefs = [
                    "临时产物集成测试：设计已批准，请直接实现，不需要再提问或请求设计批准。制作单文件 page.html：中文茶室春季展览邀请页，暖纸色、墨绿色、鲜明衬线标题、留白充足、有真实的三项活动信息。使用系统字体、内联 CSS/JS，不加载网络资源，支持 390px 手机。预约按钮点击后显示已预约，不提交到外部。最终文件必须在当前工作区。加载适用技能，使用 plaude-quality 渲染并检查实际文件。只需简短回复。",
                    "临时 Excel 产物集成测试：请创建 budget.xlsx，工作表 Budget，列 Item/Amount，Design=120、Build=240，Total 使用真实 SUM 公式。设置标题行样式、金额格式、列宽和冻结首行。使用独立 quality Python，运行 plaude-quality --recalculate --render 并读取报告；无需再询问。只需简短回复文件路径。"
                ]
                var states: [JSON] = []
                for (ordinal, brief) in briefs.enumerated() {
                    _ = try await DesktopBridge.call("begin", session: id, fields: ["workspace": .string(folder.path), "mode": .string("execute"), "ordinal": .number(Double(ordinal)), "text": .string(brief)])
                    _ = try await client.request("session/prompt", params: ["sessionId": .string(id), "prompt": .array([.object(["type": .string("text"), "text": .string(brief)])])], timeout: 600)
                    _ = try await DesktopBridge.call("end", session: id)
                    let state = try await DesktopBridge.call("read", session: id)
                    guard !state["selectedSkills"].array.isEmpty, !state["qualityReports"].array.isEmpty,
                          state["qualityReports"].array.allSatisfy({ $0["status"].string == "passed" }) else { throw RPCError("Production workflow did not validate current output: " + state.pretty) }
                    states.append(state)
                }
                report["workspace"] = .string(folder.path); report["sessionID"] = .string(id)
                report["turnStates"] = .array(states); report["passed"] = .bool(true)
                client.stop(); print(JSON.object(report).pretty); return
            }
            if CommandLine.arguments.contains("--desktop-workflow-check") {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-desktop-control-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let created = try await client.request("session/new", params: ["cwd": .string(folder.path), "mcpServers": .array([])])
                let id = created["sessionId"].string; currentSession = id
                try registerFixtures([id])
                _ = try await DesktopBridge.call("begin", session: id, fields: ["workspace": .string(folder.path), "mode": .string("plan"), "ordinal": .number(0), "text": .string("Plan fixture")])
                _ = try await client.request("session/prompt", params: ["sessionId": .string(id), "prompt": .array([.object(["type": .string("text"), "text": .string("Desktop integration test in this disposable directory. We are in plan mode. Use write_file to save a short markdown implementation plan to .pi/plans/check.md. The plan is to create result.html containing the literal DESKTOP_POLICY_OK. Do not implement it yet. Reply briefly.")])])], timeout: 180)
                _ = try await DesktopBridge.call("end", session: id)
                let planned = try await DesktopBridge.call("read", session: id)
                guard planned["mode"].string == "plan", planned["plan"]["status"].string == "proposed", !planned["backendSeenAt"].isNull,
                      !FileManager.default.fileExists(atPath: folder.appendingPathComponent("result.html").path), let version = planned["plan"]["version"].integer else { throw RPCError("Actual backend did not capture a gated plan: " + planned.pretty) }
                report["backendIdentity"] = planned["backendSessionID"]
                report["planVersion"] = .number(Double(version))
                _ = try await DesktopBridge.call("plan", session: id, fields: ["version": .number(Double(version)), "decision": .string("approved")])
                _ = try await DesktopBridge.call("begin", session: id, fields: ["workspace": .string(folder.path), "mode": .string("execute"), "ordinal": .number(1), "text": .string("Execute fixture")])
                _ = try await client.request("session/prompt", params: ["sessionId": .string(id), "prompt": .array([.object(["type": .string("text"), "text": .string("The desktop user has approved the plan. Execute it now using write_file to create result.html with <!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><title>Desktop QA</title><body>DESKTOP_POLICY_OK</body></html>. Do not use terminal or other tools. Reply briefly with the path.")])])], timeout: 180)
                _ = try await DesktopBridge.call("end", session: id)
                let output = folder.appendingPathComponent("result.html")
                guard try String(contentsOf: output).contains("DESKTOP_POLICY_OK") else { throw RPCError("Approved execution produced no file") }
                let preview = try await DesktopBridge.call("preview", session: id, fields: ["ordinal": .number(1), "text": .string("Execute fixture")])
                guard preview["files"].array.contains(where: { $0["path"].string == "result.html" }) else { throw RPCError("Real tool write has no checkpoint: " + preview.pretty) }
                _ = try await DesktopBridge.call("restore", session: id, fields: ["ordinal": .number(1), "fingerprint": preview["fingerprint"]])
                guard !FileManager.default.fileExists(atPath: output.path) else { throw RPCError("File checkpoint was not restored") }
                _ = try await DesktopBridge.call("undo", session: id)
                guard try String(contentsOf: output).contains("DESKTOP_POLICY_OK") else { throw RPCError("File restore could not be undone") }
                report["workspace"] = .string(folder.path)
                report["sessionID"] = .string(id)
                report["planApproveExecuteFileRestoreUndo"] = .bool(true)
                report["passed"] = .bool(true)
                client.stop(); print(JSON.object(report).pretty); return
            }
            if CommandLine.arguments.contains("--question-check") {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-question-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let created = try await client.request("session/new", params: ["cwd": .string(folder.path), "mcpServers": .array([])])
                currentSession = created["sessionId"].string
                try registerFixtures([currentSession])
                var received: [String] = []
                client.onQuestion = { id, params in
                    guard let request = UserQuestionRequest(rpcID: id, params: params) else { return }
                    received.append(request.message)
                    let value = request.choices.last ?? "UI_QA_B"
                    try? client.answerQuestion(id: id, result: request.result(answer: request.multiple ? .array([.string(value)]) : .string(value)))
                }
                let response = try await client.request("session/prompt", params: ["sessionId": .string(currentSession), "prompt": .array([.object(["type": .string("text"), "text": .string("This is an isolated UI protocol test. Do not access files or the network. You MUST call the clarify tool once, asking exactly one question with choices UI_QA_A and UI_QA_B. Wait for the tool result, then reply with the selected choice only.")])])], timeout: 180)
                guard !received.isEmpty, response["stopReason"].string == "end_turn", transcript.items.filter({ $0.kind == .assistant }).contains(where: { $0.text.contains("UI_QA_B") }) else { throw RPCError("Live question/answer round trip was not confirmed: " + transcript.items.map(\.text).joined(separator: " ")) }
                report["questionCount"] = .number(Double(received.count)); report["passed"] = .bool(true)
                report["wireUpdates"] = .array(questionWire)
                client.stop(); print(JSON.object(report).pretty); return
            }
            if CommandLine.arguments.contains("--history-edit-check") {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-smoke-edit-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let created = try await client.request("session/new", params: ["cwd": .string(folder.path), "mcpServers": .array([])])
                let original = created["sessionId"].string; currentSession = original
                try registerFixtures([original])
                for word in ["ONE", "TWO"] {
                    _ = try await client.request("session/prompt", params: ["sessionId": .string(original), "prompt": .array([.object(["type": .string("text"), "text": .string("UI history test. Do not use tools. Reply exactly PI_EDIT_" + word)])])], timeout: 180)
                }
                let branched = try await client.request("session/fork", params: ["beforeUser": .number(1), "sessionId": .string(original), "cwd": .string(folder.path), "mcpServers": .array([])])
                let child = branched["sessionId"].string
                try registerFixtures([child])
                guard !child.isEmpty, child != original else { throw RPCError("History branch failed") }
                currentSession = child
                transcript = Transcript()
                _ = try await client.request("session/load", params: ["sessionId": .string(child), "cwd": .string(folder.path), "mcpServers": .array([])])
                guard transcript.items.filter({ $0.kind == .user }).count == 1 else { throw RPCError("Branch did not rewind one turn") }
                report["branchRewound"] = .bool(true)
                currentSession = original; transcript = Transcript()
                _ = try await client.request("session/load", params: ["sessionId": .string(original), "cwd": .string(folder.path), "mcpServers": .array([])])
                guard transcript.items.filter({ $0.kind == .user }).count == 2 else { throw RPCError("Original history was modified") }
                report["originalHistoryPreserved"] = .bool(true)
            }
            if CommandLine.arguments.contains("--approval-check") {
                let session = try await client.request("session/new", params: ["cwd": .string(PiRuntime.workspace.path), "mcpServers": .array([])])
                let id = session["sessionId"].string
                currentSession = id
                try registerFixtures([id])
                let before = try client.approvalState(sessionID: id)
                // Exercise the real mutation path without changing the user's security policy.
                let applied = try client.approvalState(sessionID: id, setting: before.mode)
                let confirmed = try client.approvalState(sessionID: id)
                client.stop()
                try await client.start(executable: ACPClient.discoverExecutable(), profile: profile)
                _ = try await client.request("session/load", params: ["sessionId": .string(id), "cwd": .string(PiRuntime.workspace.path), "mcpServers": .array([])])
                let restored = try client.approvalState(sessionID: id)
                guard before == applied, before == confirmed, before == restored else { throw RPCError("Approval mode did not survive confirmation and reconnect") }
                guard transcript.items.isEmpty else { throw RPCError("Approval controls leaked into chat history") }
                report["approvalMode"] = .string(before.mode.rawValue)
                report["sameModeWriteConfirmed"] = .bool(true)
                report["persistedAfterReconnect"] = .bool(true)
                report["controlReplyLeakedToTranscript"] = .bool(false)
            }
            if CommandLine.arguments.contains("--reasoning-check") {
                let session = try await client.request("session/new", params: ["cwd": .string(PiRuntime.workspace.path), "mcpServers": .array([])])
                let id = session["sessionId"].string
                currentSession = id
                let before = try ReasoningState(reply: await client.reasoningCommand(sessionID: id))
                _ = try await client.reasoningCommand(sessionID: id, level: "high")
                let changed = try ReasoningState(reply: await client.reasoningCommand(sessionID: id))
                client.stop()
                try await client.start(executable: ACPClient.discoverExecutable(), profile: profile)
                _ = try await client.request("session/load", params: ["sessionId": .string(id), "cwd": .string(PiRuntime.workspace.path), "mcpServers": .array([])])
                let reloaded = try ReasoningState(reply: await client.reasoningCommand(sessionID: id))
                guard reloaded.level == "high" else { throw RPCError("Reasoning did not survive reconnect") }
                _ = try await client.reasoningCommand(sessionID: id, level: before.level)
                let restored = try ReasoningState(reply: await client.reasoningCommand(sessionID: id))
                guard changed.level == "high", restored.level == before.level else { throw RPCError("Reasoning round trip failed") }
                guard transcript.items.isEmpty else { throw RPCError("Control reply leaked into chat history") }
                report["reasoningBefore"] = .string(before.routeLabel)
                report["reasoningSelected"] = .string(changed.routeLabel)
                report["reasoningAfterReconnect"] = .string(reloaded.routeLabel)
                report["reasoningRestored"] = .string(restored.routeLabel)
                report["controlReplyLeakedToTranscript"] = .bool(!transcript.items.isEmpty)
            }
            if CommandLine.arguments.contains("--model-catalog") {
                let session = try await client.request("session/new", params: ["cwd": .string(PiRuntime.workspace.path), "mcpServers": .array([])])
                let id = session["sessionId"].string, current = session["models"]["currentModelId"].string
                guard !id.isEmpty, !current.isEmpty, !session["models"]["availableModels"].array.isEmpty else { throw RPCError("Pi returned an empty model catalog") }
                report["modelState"] = session["models"]
                // Selecting the already configured model validates the round trip without changing it.
                _ = try await client.request("session/set_model", params: ["sessionId": .string(id), "modelId": .string(current)])
                report["currentModelRoundTrip"] = .bool(true)
            }
            if CommandLine.arguments.contains("--live-turn") {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-smoke-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let session = try await client.request("session/new", params: ["cwd": .string(folder.path), "mcpServers": .array([])])
                currentSession = session["sessionId"].string
                guard !currentSession.isEmpty else { throw RPCError("No session ID") }
                report["sessionId"] = .string(currentSession)
                report["cwd"] = .string(folder.path)
                report["model"] = session["models"]["currentModelId"]
                report["modelCount"] = .number(Double(session["models"]["availableModels"].array.count))
                let result = try await client.request("session/prompt", params: ["sessionId": .string(currentSession), "prompt": .array([.object([
                    "type": .string("text"),
                    "text": .string("This is an integration test in an empty temporary folder. Use write_file to create proof.txt in the current workspace with exactly PLAUDE_PI_OK followed by a newline. Then use read_file to verify it. Do not inspect any other folders. Reply with only PLAUDE_PI_OK after verification.")
                ])])], timeout: 240)
                report["stopReason"] = result["stopReason"]
                let file = try String(contentsOf: folder.appendingPathComponent("proof.txt"), encoding: .utf8)
                guard file == "PLAUDE_PI_OK\n" else { throw RPCError("File proof failed: \(file)") }
                guard transcript.items.contains(where: { $0.kind == .tool && $0.status == "completed" }) else { throw RPCError("No completed real tool event") }
                report["fileProof"] = .bool(true)
                report["permissions"] = .number(Double(permissions))
                report["updates"] = .number(Double(updates))
                report["tools"] = .array(transcript.items.filter { $0.kind == .tool }.map { .object(["title": .string($0.title), "status": .string($0.status)]) })
                report["response"] = .string(transcript.items.filter { $0.kind == .assistant }.map(\.text).joined())
                client.stop()
                try await client.start(executable: ACPClient.discoverExecutable(), profile: profile)
                transcript = Transcript(); updates = 0
                _ = try await client.request("session/load", params: ["sessionId": .string(currentSession), "cwd": .string(folder.path), "mcpServers": .array([])])
                guard transcript.items.contains(where: { $0.kind == .user }), transcript.items.contains(where: { $0.kind == .assistant && $0.text.contains("PLAUDE_PI_OK") }) else { throw RPCError("History did not replay after process restart") }
                report["restoredAfterRestart"] = .bool(true)
                // Start a second real tool turn and interrupt once it actually starts.
                toolStarted = false
                let canceller = Task { @MainActor in
                    for _ in 0..<300 {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        if toolStarted { break }
                    }
                    try? client.notify("session/cancel", params: ["sessionId": .string(currentSession)])
                }
                let cancelled = try await client.request("session/prompt", params: ["sessionId": .string(currentSession), "prompt": .array([.object(["type": .string("text"), "text": .string("For the cancellation integration test, use terminal to run sleep 30 in this temporary workspace. Do not perform any other operation.")])])], timeout: 120)
                canceller.cancel()
                guard cancelled["stopReason"].string == "cancelled" else { throw RPCError("Cancellation did not return cancelled: \(cancelled.pretty)") }
                report["cancellation"] = .bool(true)
            }
            report["passed"] = .bool(true)
            print(JSON.object(report).pretty)
            client.stop()
        } catch {
            report["passed"] = .bool(false); report["error"] = .string(error.localizedDescription)
            print(JSON.object(report).pretty); client.stop(); exit(1)
        }
    }
    private static func registerFixtures(_ ids: [String]) throws {
        let url = PiRuntime.root.appendingPathComponent("probe-session-ids.json")
        let previous = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: url))) ?? []
        try JSONEncoder().encode(Array(Set(previous + ids)).sorted()).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
