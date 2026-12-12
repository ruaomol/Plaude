import Foundation
import PiKit

/// Read-only resolver for Antigravity 2.0 `image-generator` subagents and generated images.
///
/// Antigravity 2.0 generates images asynchronously by calling
/// `invoke_subagent(TypeName: "image-generator", ...)` whose subagent calls
/// `generate_image` and writes assets under `~/.gemini/antigravity/brain/<sessionId>/`.
/// Because `session/prompt` returns as soon as the parent yields to wait for the
/// subagent wakeup, this helper inspects the persisted session/subagent state to:
/// 1. Map each `image-generator` tool call to its live status (`running`/`completed`/`failed`),
///    requested aspect ratio, editing flag, error message, and resolved image path.
/// 2. Detect when background subagent / wakeup work is still active so `AppStore` can
///    sync the transcript and reveal newly generated images as soon as they land on disk.
enum AntigravityImageArtifacts {
    struct Resolution: Equatable, Sendable {
        enum State: String, Sendable { case running, completed, failed }
        let state: State
        let path: String?
        let aspectRatio: String?
        let error: String?
        let editing: Bool
    }

    private struct SubagentRecord {
        let id: String
        let role: String
        let spawnStepIndex: Int
        let spawnDate: Date?
        let transcriptURL: URL
        let transcriptModified: Date?
        let aspectRatio: String?
        let imageNames: [String]
        let reportedPaths: [String]
        let error: String?
        let editing: Bool
        let isRunning: Bool
        let didFinish: Bool
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]

    private static let absoluteImagePathRegex = try! NSRegularExpression(
        pattern: #"(?:file://)?(/(?:[^`"'()\s<>\\]+\\ )*(?:[^`"'()\s<>]+)\.(?:png|jpe?g|webp|gif))"#,
        options: [.caseInsensitive]
    )
    private static let backtickImagePathRegex = try! NSRegularExpression(
        pattern: #"`((?:file://|sandbox:/|/)[^`\n]+?\.(?:png|jpe?g|webp|gif))`"#,
        options: [.caseInsensitive]
    )
    private static let promptAspectRegex = try! NSRegularExpression(
        pattern: #"\b(16:9|9:16|4:3|3:4|3:2|2:3|4:5|5:4|1:1|21:9)\b"#
    )

    static var brainRoot: URL {
        let env = ProcessInfo.processInfo.environment
        let gemini = env["GEMINI_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini", isDirectory: true)
        let appData = env["PLAUDE_ANTIGRAVITY_APP_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = (appData?.isEmpty == false ? appData! : "antigravity")
        return gemini.appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent("brain", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath()
    }

    static func sessionDirectory(nativeSessionID: String) -> URL? {
        let clean = nativeSessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/"), !clean.contains(".."), !clean.utf8.contains(0) else { return nil }
        let url = brainRoot.appendingPathComponent(clean, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(brainRoot.path + "/"), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    static func isImageGeneratorSubagent(_ item: TranscriptItem) -> Bool {
        guard item.kind == .tool else { return false }
        let agName = item.antigravityTool?.name.lowercased().replacingOccurrences(of: "-", with: "_") ?? ""
        let rawName = item.toolName.lowercased().replacingOccurrences(of: "-", with: "_")
        guard agName == "invoke_subagent" || rawName == "invoke_subagent" || rawName == "run invoke_subagent" else {
            return false
        }
        let typeName = [
            item.input["TypeName"].string,
            item.input["typeName"].string,
            item.input["type_name"].string
        ].first { !$0.isEmpty }?.lowercased().replacingOccurrences(of: "_", with: "-") ?? ""
        return typeName == "image-generator"
    }

    /// Extracts backtick-quoted local image paths from assistant prose (e.g. `` `/Users/.../art.png` ``).
    static func backtickImagePaths(in text: String) -> [String] {
        guard text.contains("`") else { return [] }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        var seen = Set<String>()
        var result: [String] = []
        for match in backtickImagePathRegex.matches(in: text, range: range) {
            let raw = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty, seen.insert(raw).inserted { result.append(raw) }
        }
        return result
    }

    /// Lightweight stat-only fingerprint used by `AppStore` to detect new images or subagent wakeups
    /// without invoking `agy acp` unnecessarily.
    static func sessionFingerprint(nativeSessionID: String) -> String {
        guard let dir = sessionDirectory(nativeSessionID: nativeSessionID) else { return "" }
        let fm = FileManager.default
        var parts: [String] = []
        let parentLog = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
        parts.append("p:" + statStamp(parentLog))

        let subDir = dir.appendingPathComponent(".system_generated/subagents")
        if let entries = try? fm.contentsOfDirectory(at: subDir, includingPropertiesForKeys: nil) {
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where entry.pathExtension == "json" {
                let subID = entry.deletingPathExtension().lastPathComponent
                let subLog = brainRoot.appendingPathComponent(subID).appendingPathComponent(".system_generated/logs/transcript.jsonl")
                parts.append("s:" + subID + ":" + statStamp(subLog))
            }
        }
        if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]) {
            for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard imageExtensions.contains(file.pathExtension.lowercased()),
                      !file.lastPathComponent.hasPrefix(".") else { continue }
                parts.append("i:" + file.lastPathComponent + ":" + statStamp(file))
            }
        }
        return parts.joined(separator: "|")
    }

    /// Returns true if an Antigravity session currently has an active `image-generator` subagent
    /// or an active post-wakeup parent turn executing in the background.
    static func hasPendingBackgroundWork(nativeSessionID: String, items: [TranscriptItem], workspace: String) -> Bool {
        guard let dir = sessionDirectory(nativeSessionID: nativeSessionID) else { return false }
        let resolutions = resolve(items: items, nativeSessionID: nativeSessionID, workspace: workspace, sessionActive: false)
        if resolutions.values.contains(where: { $0.state == .running }) { return true }
        // Also check if parent transcript.jsonl was just updated with an unfinished wakeup turn.
        let parentLog = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
        if let state = inspectParentTranscript(at: parentLog) {
            if state.hasActiveTurn { return true }
            // Parent woke up and added more planner/tool steps than what we've replayed so far.
            let loadedAssistantCount = items.filter { $0.kind == .assistant && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            if state.assistantReplyCount > loadedAssistantCount { return true }
        }
        return false
    }

    /// Resolves every Antigravity image generation tool item in `items` to its live status and image file.
    static func resolve(items: [TranscriptItem], nativeSessionID: String, workspace: String, sessionActive: Bool) -> [String: Resolution] {
        let imageItems = items.filter { isImageGeneratorSubagent($0) || isDirectAntigravityImageTool($0) }
        guard !imageItems.isEmpty else { return [:] }

        let sessionDir = sessionDirectory(nativeSessionID: nativeSessionID)
        let subagents = sessionDir.map { loadImageSubagents(in: $0) } ?? []
        let topLevelImages = sessionDir.map { listTopLevelImages(in: $0) } ?? []
        let parentState = sessionDir.flatMap { inspectParentTranscript(at: $0.appendingPathComponent(".system_generated/logs/transcript.jsonl")) }

        var usedSubagentIDs = Set<String>()
        var claimedPaths = Set<String>()
        var results: [String: Resolution] = [:]

        for (position, item) in imageItems.enumerated() {
            let prompt = item.input["Prompt"].string.isEmpty ? item.input["prompt"].string : item.input["Prompt"].string
            let role = item.input["Role"].string.isEmpty ? item.input["role"].string : item.input["Role"].string
            let promptEditing = item.input["editing"] == .bool(true)
                || !item.input["ImagePaths"].array.isEmpty
                || !item.input["image_url"].string.isEmpty
                || !item.input["reference_image_urls"].array.isEmpty
                || prompt.localizedCaseInsensitiveContains("edit the image")
                || prompt.localizedCaseInsensitiveContains("reference image")

            // Match to persisted image-generator subagent record.
            let matchedSubagent: SubagentRecord? = {
                guard isImageGeneratorSubagent(item), !subagents.isEmpty else { return nil }
                if !role.isEmpty, let exact = subagents.first(where: { !usedSubagentIDs.contains($0.id) && $0.role == role }) {
                    usedSubagentIDs.insert(exact.id)
                    return exact
                }
                if position < subagents.count, !usedSubagentIDs.contains(subagents[position].id) {
                    usedSubagentIDs.insert(subagents[position].id)
                    return subagents[position]
                }
                if let next = subagents.first(where: { !usedSubagentIDs.contains($0.id) }) {
                    usedSubagentIDs.insert(next.id)
                    return next
                }
                return nil
            }()

            let aspect = matchedSubagent?.aspectRatio
                ?? nonEmpty(item.input["AspectRatio"].string)
                ?? nonEmpty(item.input["aspect_ratio"].string)
                ?? extractAspectRatio(from: prompt)
            let editing = matchedSubagent?.editing ?? promptEditing

            // Resolve candidate image path in strict priority order.
            let resolvedPath = findResolvedImagePath(
                item: item,
                prompt: prompt,
                subagent: matchedSubagent,
                topLevelImages: topLevelImages,
                workspace: workspace,
                claimedPaths: &claimedPaths
            )

            if let resolvedPath {
                results[item.id] = Resolution(state: .completed, path: resolvedPath, aspectRatio: aspect, error: nil, editing: editing)
                continue
            }

            // No file on disk yet: classify cleanly as running vs failed.
            let parentStillWorking = parentState?.hasActiveTurn == true
            let recentlySpawned: Bool = {
                if let ts = item.timestamp, Date().timeIntervalSince(ts) < 95 { return true }
                if let spawn = matchedSubagent?.spawnDate, Date().timeIntervalSince(spawn) < 95 { return true }
                return false
            }()

            if item.status == "failed" || item.status == "cancelled" || item.status == "stopped" {
                results[item.id] = Resolution(
                    state: .failed,
                    path: nil,
                    aspectRatio: aspect,
                    error: matchedSubagent?.error ?? nonEmpty(item.input["error"].string),
                    editing: editing
                )
            } else if matchedSubagent?.isRunning == true || parentStillWorking {
                results[item.id] = Resolution(state: .running, path: nil, aspectRatio: aspect, error: nil, editing: editing)
            } else if let error = matchedSubagent?.error, matchedSubagent?.didFinish == true {
                results[item.id] = Resolution(state: .failed, path: nil, aspectRatio: aspect, error: error, editing: editing)
            } else if sessionActive || (matchedSubagent == nil && recentlySpawned) {
                results[item.id] = Resolution(state: .running, path: nil, aspectRatio: aspect, error: nil, editing: editing)
            } else {
                results[item.id] = Resolution(
                    state: .failed,
                    path: nil,
                    aspectRatio: aspect,
                    error: matchedSubagent?.error,
                    editing: editing
                )
            }
        }
        return results
    }

    // MARK: - Private Helpers

    private static func isDirectAntigravityImageTool(_ item: TranscriptItem) -> Bool {
        guard item.kind == .tool, let ag = item.antigravityTool else { return false }
        let normalized = ag.name.lowercased().replacingOccurrences(of: "-", with: "_")
        return ["generate_image", "image_generate", "create_image"].contains(normalized)
    }

    private static func nonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func statStamp(_ url: URL) -> String {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return "-" }
        let size = values.fileSize ?? 0
        let mtime = Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        return "\(size):\(mtime)"
    }

    private static func findResolvedImagePath(
        item: TranscriptItem,
        prompt: String,
        subagent: SubagentRecord?,
        topLevelImages: [URL],
        workspace: String,
        claimedPaths: inout Set<String>
    ) -> String? {
        var candidates: [String] = []
        // 1. Direct tool path / locations
        if !item.input["path"].string.isEmpty { candidates.append(item.input["path"].string) }
        if !item.toolFilePath.isEmpty { candidates.append(item.toolFilePath) }
        if let locations = item.antigravityTool?.locations {
            candidates += locations.map(\.path)
        }
        // 2. Paths reported by subagent (most recent first)
        if let reported = subagent?.reportedPaths {
            candidates += reported.reversed()
        }
        // 3. Explicit paths requested in Prompt (also finds parent fallback renders!)
        candidates += extractImagePaths(from: prompt)

        for raw in candidates {
            if let verified = verifyTrustedImage(rawPath: raw, workspace: workspace), !claimedPaths.contains(verified) {
                claimedPaths.insert(verified)
                return verified
            }
        }

        // 4. Match top-level brain/<sessionId>/<ImageName>* files (e.g. `dualsense_hero_angle_1795329693993.jpg`)
        var prefixes: [String] = []
        if let names = subagent?.imageNames {
            prefixes += names.reversed().map { stripExtension($0).lowercased() }
        }
        for raw in extractImagePaths(from: prompt) {
            let base = URL(fileURLWithPath: raw).deletingPathExtension().lastPathComponent.lowercased()
            if !base.isEmpty { prefixes.append(base) }
        }
        let sortedImages = topLevelImages.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
        for prefix in prefixes where !prefix.isEmpty {
            if let match = sortedImages.first(where: { url in
                let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                let path = url.standardizedFileURL.resolvingSymlinksInPath().path
                return !claimedPaths.contains(path) && (stem == prefix || stem.hasPrefix(prefix + "_"))
            }) {
                let path = match.standardizedFileURL.resolvingSymlinksInPath().path
                if verifyTrustedImage(rawPath: path, workspace: workspace) != nil {
                    claimedPaths.insert(path)
                    return path
                }
            }
        }
        return nil
    }

    private static func verifyTrustedImage(rawPath: String, workspace: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.utf8.contains(0) else { return nil }
        let unprefixed = trimmed.hasPrefix("sandbox:/") ? String(trimmed.dropFirst("sandbox:".count)) : trimmed
        let decoded = unprefixed.removingPercentEncoding ?? unprefixed
        let url: URL
        if decoded.hasPrefix("file://"), let parsed = URL(string: unprefixed), parsed.isFileURL { url = parsed }
        else if decoded.hasPrefix("/") { url = URL(fileURLWithPath: decoded) }
        else if workspace.hasPrefix("/") { url = URL(fileURLWithPath: workspace).appendingPathComponent(decoded) }
        else { return nil }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        let ext = resolved.pathExtension.lowercased()
        guard imageExtensions.contains(ext) else { return nil }
        var roots = [brainRoot]
        if workspace.hasPrefix("/") {
            roots.append(URL(fileURLWithPath: workspace).standardizedFileURL.resolvingSymlinksInPath())
        }
        guard roots.contains(where: { resolved.path.hasPrefix($0.path + "/") }),
              let artifact = LocalArtifact(url: resolved),
              (1...32 * 1024 * 1024).contains(artifact.byteCount) else { return nil }
        return resolved.path
    }

    private static func listTopLevelImages(in dir: URL) -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]
        ) else { return [] }
        return entries.filter { url in
            guard !url.lastPathComponent.hasPrefix("."),
                  imageExtensions.contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
            return true
        }
    }

    private static func loadImageSubagents(in sessionDir: URL) -> [SubagentRecord] {
        let subDir = sessionDir.appendingPathComponent(".system_generated/subagents")
        guard let entries = try? FileManager.default.contentsOfDirectory(at: subDir, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return []
        }
        var records: [SubagentRecord] = []
        for entry in entries where entry.pathExtension == "json" {
            guard let data = try? Data(contentsOf: entry),
                  let meta = try? JSONDecoder().decode(JSON.self, from: data) else { continue }
            let typeName = meta["subagentDescriptor"]["typeName"].string.lowercased().replacingOccurrences(of: "_", with: "-")
            guard typeName == "image-generator" else { continue }
            let subID = meta["conversationId"].string
            guard !subID.isEmpty, !subID.contains("/"), !subID.contains("..") else { continue }
            let role = meta["subagentDescriptor"]["role"].string
            let spawnStep = meta["spawnStepIndex"].integer ?? Int.max
            let spawnDate = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            let transcriptURL = brainRoot.appendingPathComponent(subID).appendingPathComponent(".system_generated/logs/transcript.jsonl")
            records.append(parseSubagentTranscript(id: subID, role: role, spawnStep: spawnStep, spawnDate: spawnDate, url: transcriptURL))
        }
        return records.sorted { lhs, rhs in
            lhs.spawnStepIndex == rhs.spawnStepIndex ? lhs.id < rhs.id : lhs.spawnStepIndex < rhs.spawnStepIndex
        }
    }

    private static func parseSubagentTranscript(id: String, role: String, spawnStep: Int, spawnDate: Date?, url: URL) -> SubagentRecord {
        let mtime = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard let raw = try? Data(contentsOf: url), raw.count <= 4 * 1024 * 1024,
              let text = String(data: raw, encoding: .utf8) else {
            let fresh = spawnDate.map { Date().timeIntervalSince($0) < 90 } ?? false
            return SubagentRecord(id: id, role: role, spawnStepIndex: spawnStep, spawnDate: spawnDate,
                                  transcriptURL: url, transcriptModified: mtime, aspectRatio: nil,
                                  imageNames: [], reportedPaths: [], error: nil, editing: false,
                                  isRunning: fresh, didFinish: false)
        }

        var aspectRatio: String?
        var imageNames: [String] = []
        var reportedPaths: [String] = []
        var lastError: String?
        var editing = false
        var lastStepType = ""
        var lastStepStatus = ""
        var lastToolNames: [String] = []
        var sawSendMessage = false

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let data = line.data(using: .utf8),
                  let step = try? JSONDecoder().decode(JSON.self, from: data) else { continue }
            let type = step["type"].string
            let status = step["status"].string
            let content = step["content"].string
            lastStepType = type
            lastStepStatus = status
            lastToolNames = []

            for call in step["tool_calls"].array {
                let name = (call["name"].string.isEmpty ? call["tool_name"].string : call["name"].string).lowercased()
                lastToolNames.append(name)
                let args = call["args"].isNull ? call["arguments"] : call["args"]
                if name == "generate_image" {
                    if let ar = unquote(args["AspectRatio"].string) ?? unquote(args["aspect_ratio"].string) {
                        aspectRatio = ar
                    }
                    if let imageName = unquote(args["ImageName"].string) ?? unquote(args["image_name"].string) {
                        imageNames.append(imageName)
                    }
                    let refs = unquote(args["ImagePaths"].string) ?? ""
                    if !refs.isEmpty && refs != "[]" { editing = true }
                    if !args["ImagePaths"].array.isEmpty { editing = true }
                } else if name == "send_message" {
                    sawSendMessage = true
                    let message = unquote(args["Message"].string) ?? args["Message"].string
                    reportedPaths += extractImagePaths(from: message)
                    if let err = summarizeError(from: message) { lastError = err }
                }
            }

            if type == "GENERIC" {
                reportedPaths += extractImagePaths(from: content)
                if status == "ERROR" {
                    if let err = summarizeError(from: content) { lastError = err }
                }
            }
        }

        let recentWrite = mtime.map { Date().timeIntervalSince($0) < 25 } ?? false
        let terminalPlanner = lastStepType == "PLANNER_RESPONSE" && lastToolNames.isEmpty && lastStepStatus == "DONE"
        let stillRunning: Bool
        if terminalPlanner && (sawSendMessage || !reportedPaths.isEmpty || lastError != nil) {
            stillRunning = false
        } else if lastStepType == "SYSTEM_MESSAGE" || lastStepType == "USER_INPUT" || !lastToolNames.isEmpty {
            stillRunning = recentWrite || (spawnDate.map { Date().timeIntervalSince($0) < 120 } ?? false)
        } else {
            stillRunning = !terminalPlanner && recentWrite
        }

        return SubagentRecord(
            id: id, role: role, spawnStepIndex: spawnStep, spawnDate: spawnDate,
            transcriptURL: url, transcriptModified: mtime,
            aspectRatio: aspectRatio, imageNames: imageNames, reportedPaths: reportedPaths,
            error: lastError, editing: editing, isRunning: stillRunning, didFinish: terminalPlanner
        )
    }

    private struct ParentTranscriptState {
        let hasActiveTurn: Bool
        let assistantReplyCount: Int
    }

    private static func inspectParentTranscript(at url: URL) -> ParentTranscriptState? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let size = values.fileSize, size > 0, size <= 12 * 1024 * 1024,
              let raw = try? Data(contentsOf: url),
              let text = String(data: raw, encoding: .utf8) else { return nil }
        let mtime = values.contentModificationDate
        var assistantReplies = 0
        var lastType = ""
        var lastStatus = ""
        var lastHasTools = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let data = line.data(using: .utf8),
                  let step = try? JSONDecoder().decode(JSON.self, from: data) else { continue }
            let type = step["type"].string
            let status = step["status"].string
            let content = step["content"].string.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasTools = !step["tool_calls"].array.isEmpty
            if type == "PLANNER_RESPONSE" && !content.isEmpty { assistantReplies += 1 }
            lastType = type
            lastStatus = status
            lastHasTools = hasTools
        }
        let recent = mtime.map { Date().timeIntervalSince($0) < 45 } ?? false
        let waitingForModel = lastType == "SYSTEM_MESSAGE" || lastType == "GENERIC" || (lastType == "PLANNER_RESPONSE" && lastHasTools) || lastStatus == "RUNNING"
        return ParentTranscriptState(hasActiveTurn: recent && waitingForModel, assistantReplyCount: assistantReplies)
    }

    private static func unquote(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""),
           let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(String.self, from: data) {
            let clean = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
        return trimmed
    }

    private static func stripExtension(_ name: String) -> String {
        URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
    }

    private static func extractAspectRatio(from text: String) -> String? {
        let ns = text as NSString
        guard let match = promptAspectRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func extractImagePaths(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        var seen = Set<String>()
        var paths: [String] = []
        // Prefer backticked paths first because they preserve spaces in directories like `Application Support`.
        for match in backtickImagePathRegex.matches(in: text, range: range) {
            let candidate = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty, seen.insert(candidate).inserted { paths.append(candidate) }
        }
        for match in absoluteImagePathRegex.matches(in: text, range: range) {
            let candidate = ns.substring(with: match.range(at: 1))
                .replacingOccurrences(of: "\\ ", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty, seen.insert(candidate).inserted { paths.append(candidate) }
        }
        return paths
    }

    private static func summarizeError(from text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("model_capacity_exhausted") || lower.contains("no capacity available") || lower.contains("503 service unavailable") {
            return "图像生成服务暂时繁忙（503），请稍后重试。"
        }
        if lower.contains("quota") || lower.contains("429") || lower.contains("rate limit") {
            return "图像生成额度受限，请稍后重试。"
        }
        if lower.contains("safety") || lower.contains("blocked") || lower.contains("policy") {
            return "该图像请求触发安全策略，请调整描述后重试。"
        }
        if lower.contains("image failed to generate") || lower.contains("could not generate") {
            return "图片生成失败，请稍后重试。"
        }
        return nil
    }
}
