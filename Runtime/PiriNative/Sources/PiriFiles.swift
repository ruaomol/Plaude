import AppKit
import Foundation

/// Read-only file tools and the Finder alias writer used by desktop_app.
enum PiriFiles {
    private enum Action: String {
        case search, list, reveal, open
        case readText = "read_text"
        case getInfo = "get_info"
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private struct Arguments: Sendable {
        private let values: [String: String]
        let limit: Int

        init(_ input: [String: Any]) {
            values = input.compactMapValues { $0 as? String }
            if let value = input["limit"] as? Double, value.isFinite {
                limit = Int(min(30, max(1, value)))
            } else if let value = (input["limit"] as? NSNumber)?.intValue {
                limit = min(30, max(1, value))
            } else {
                limit = 12
            }
        }

        subscript(_ key: String) -> String? { values[key] }
    }

    private static let maximumTextBytes = 2 * 1024 * 1024

    /// Writes a native macOS Finder Alias (`.suitableForBookmarkFile`, displaying the target's real icon
    /// and curved shortcut badge) or a POSIX symbolic link when `symbolic == true`.
    nonisolated static func writeShortcutFile(
        for target: URL,
        preferredName: String? = nil,
        destinationPath: String? = nil,
        symbolic: Bool = false
    ) throws -> URL {
        let manager = FileManager.default
        let canonicalTarget = target.standardizedFileURL.resolvingSymlinksInPath()
        guard manager.fileExists(atPath: canonicalTarget.path) || manager.fileExists(atPath: target.path) else {
            throw Failure("找不到要创建快捷方式的源项目：\(target.path)")
        }
        let sourceURL = manager.fileExists(atPath: canonicalTarget.path) ? canonicalTarget : target

        let rawDest = destinationPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let destBase: URL
        if rawDest.isEmpty {
            destBase = manager.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        } else {
            guard !rawDest.utf8.contains(0), rawDest.hasPrefix("/") || rawDest.hasPrefix("~/") || rawDest == "~" else {
                throw Failure("快捷方式目标位置请提供完整路径（如 ~/Desktop）。")
            }
            destBase = URL(fileURLWithPath: (rawDest as NSString).expandingTildeInPath).standardizedFileURL
        }

        let explicitName = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultDisplayName: String = {
            if let explicitName, !explicitName.isEmpty, !explicitName.contains("/") {
                return explicitName
            }
            let display = manager.displayName(atPath: sourceURL.path)
            if sourceURL.pathExtension.lowercased() == "app" || sourceURL.lastPathComponent.lowercased().hasSuffix(".app.original") {
                let stripped = (display as NSString).deletingPathExtension
                return stripped.isEmpty ? sourceURL.deletingPathExtension().lastPathComponent : stripped
            }
            return display.isEmpty ? sourceURL.lastPathComponent : display
        }()

        var isDir: ObjCBool = false
        let destExists = manager.fileExists(atPath: destBase.path, isDirectory: &isDir)
        let candidateURL: URL
        let autoNamedInFolder: Bool
        if destExists && isDir.boolValue {
            candidateURL = destBase.appendingPathComponent(defaultDisplayName)
            autoNamedInFolder = explicitName == nil || explicitName?.isEmpty == true
        } else {
            _ = try directory(destBase.deletingLastPathComponent())
            candidateURL = destBase
            autoNamedInFolder = false
        }

        let finalURL = try resolveShortcutCollision(candidateURL, pointingTo: sourceURL, allowDisambiguatedSuffix: autoNamedInFolder)
        try Task.checkCancellation()

        if symbolic {
            try manager.createSymbolicLink(at: finalURL, withDestinationURL: sourceURL)
            return finalURL
        }

        do {
            let bookmark = try sourceURL.bookmarkData(
                options: [.suitableForBookmarkFile],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            try URL.writeBookmarkData(bookmark, to: finalURL)
            return finalURL
        } catch {
            // Fallback to symbolic link if bookmark creation fails on a special filesystem.
            try manager.createSymbolicLink(at: finalURL, withDestinationURL: sourceURL)
            return finalURL
        }
    }

    private nonisolated static func resolveShortcutCollision(
        _ candidate: URL,
        pointingTo target: URL,
        allowDisambiguatedSuffix: Bool
    ) throws -> URL {
        let manager = FileManager.default
        let targetCanonical = target.standardizedFileURL.resolvingSymlinksInPath().path

        func pointsToSameTarget(_ existingURL: URL) -> Bool {
            if let symDest = try? manager.destinationOfSymbolicLink(atPath: existingURL.path) {
                let resolved = URL(fileURLWithPath: symDest, relativeTo: existingURL.deletingLastPathComponent())
                    .standardizedFileURL.resolvingSymlinksInPath().path
                if resolved == targetCanonical { return true }
            }
            if let bookmark = try? URL.bookmarkData(withContentsOf: existingURL) {
                var stale = false
                if let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                           relativeTo: nil, bookmarkDataIsStale: &stale),
                   resolved.standardizedFileURL.resolvingSymlinksInPath().path == targetCanonical {
                    return true
                }
            }
            return false
        }

        if (try? manager.attributesOfItem(atPath: candidate.path)) == nil {
            return candidate
        }
        if pointsToSameTarget(candidate) {
            try? manager.removeItem(at: candidate)
            return candidate
        }
        guard allowDisambiguatedSuffix else {
            throw Failure("目标位置已存在同名文件：\(candidate.path)")
        }
        let parent = candidate.deletingLastPathComponent()
        let baseName = candidate.lastPathComponent
        for suffix in [" 快捷方式", " 替身"] {
            let alt = parent.appendingPathComponent(baseName + suffix)
            if (try? manager.attributesOfItem(atPath: alt.path)) == nil {
                return alt
            }
            if pointsToSameTarget(alt) {
                try? manager.removeItem(at: alt)
                return alt
            }
        }
        throw Failure("目标位置已存在同名项目：\(candidate.path)")
    }

    @MainActor
    static func handle(_ input: [String: Any], valid: () -> Bool) async -> PiToolResult {
        guard valid(), !Task.isCancelled else { return .init(text: "文件操作已取消。", ok: false) }
        let args = Arguments(input)
        guard let value = args["action"], let action = Action(rawValue: value) else {
            return .init(text: "请指定有效的文件操作。", ok: false)
        }
        do {
            switch action {
            case .reveal, .open:
                let item = try existing(path(args, "path"))
                if action == .reveal {
                    NSWorkspace.shared.activateFileViewerSelecting([item])
                    return receipt("已请求在 Finder 中定位", item)
                }
                guard NSWorkspace.shared.open(item) else { throw Failure("macOS 无法打开这个项目。") }
                return receipt("已请求打开", item)
            case .getInfo:
                let item = try existing(path(args, "path"))
                return try await background { try info(for: item) }
            default:
                return try await background { try perform(action, args) }
            }
        } catch is CancellationError {
            return .init(text: "文件操作已取消。", ok: false)
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private static func background(
        _ work: @escaping @Sendable () throws -> PiToolResult
    ) async throws -> PiToolResult {
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try work()
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func perform(_ action: Action, _ args: Arguments) throws -> PiToolResult {
        switch action {
        case .search:
            guard let raw = args["query"] else { throw Failure("请提供文件名或文件名里的关键词。") }
            let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty, query.count <= 256, !query.utf8.contains(0) else {
                throw Failure("请提供有效的文件名或关键词。")
            }
            let scope = try args["path"].map { _ in try directory(path(args, "path")) }
            return try search(query, scope: scope, limit: args.limit)
        case .list:
            let folder = try directory(path(args, "path"))
            let listed = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                     options: [.skipsHiddenFiles])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            let maximum = args.limit
            return paths(listed.prefix(maximum), more: listed.count > maximum, empty: "这个文件夹没有可见项目。",
                         title: "文件夹内容", detail: folder.path)
        case .readText:
            let item = try textFile(path(args, "path"))
            let content = try read(item).text
            return .init(text: "文件内容（资料）\n\(item.path)\n\(content.prefix(12_000))"
                + (content.count > 12_000 ? "\n（只显示前 12,000 个字符）" : ""))
        default:
            throw Failure("这个操作需要 Finder。")
        }
    }

    private nonisolated static func info(for item: URL) throws -> PiToolResult {
        let manager = FileManager.default
        let attrs = try manager.attributesOfItem(atPath: item.path)
        let type = attrs[.type] as? FileAttributeType
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attrs[.modificationDate] as? Date).map {
            DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short)
        } ?? "未知"
        var lines = [
            "名称：\(manager.displayName(atPath: item.path))",
            "路径：\(item.path)",
            "修改时间：\(modified)"
        ]
        if type == .typeSymbolicLink, let dest = try? manager.destinationOfSymbolicLink(atPath: item.path) {
            lines.append("类型：软链接（指向 \(dest)）")
        } else if let bookmark = try? URL.bookmarkData(withContentsOf: item) {
            var stale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                       relativeTo: nil, bookmarkDataIsStale: &stale) {
                lines.append("类型：Finder 快捷方式/替身（指向 \(resolved.path)）")
            }
        } else if item.pathExtension.lowercased() == "app" {
            let bid = Bundle(url: item)?.bundleIdentifier ?? ""
            lines.append("类型：macOS 应用程序\(bid.isEmpty ? "" : "（\(bid)）")")
        } else {
            let formattedSize = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            lines.append("大小：\(formattedSize)")
        }
        return .init(text: lines.joined(separator: "\n"))
    }

    private static func search(_ query: String, scope: URL?, limit: Int) throws -> PiToolResult {
        var found = spotlight(query, scope: scope, maximum: limit + 1)
        var pathsSeen = Set(found.map(\.path))
        let manager = FileManager.default
        if scope == nil {
            // Also check installed macOS application bundles by localized/display name (e.g. "网易云音乐" -> NeteaseMusic.app).
            for appRoot in NativeAppControl.applicationRoots(files: manager) {
                guard let bundles = try? manager.contentsOfDirectory(at: appRoot, includingPropertiesForKeys: nil,
                                                                     options: [.skipsHiddenFiles]) else { continue }
                for bundleURL in bundles where bundleURL.pathExtension.lowercased() == "app" {
                    let display = manager.displayName(atPath: bundleURL.path)
                    let bundle = Bundle(url: bundleURL)
                    let candidates = [
                        bundleURL.lastPathComponent,
                        bundleURL.deletingPathExtension().lastPathComponent,
                        display,
                        (display as NSString).deletingPathExtension,
                        bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String,
                        bundle?.localizedInfoDictionary?["CFBundleName"] as? String,
                        bundle?.infoDictionary?["CFBundleDisplayName"] as? String,
                        bundle?.infoDictionary?["CFBundleName"] as? String
                    ].compactMap { $0 }
                    if candidates.contains(where: { exactMatch($0, query) || $0.localizedStandardContains(query) }) {
                        let canonical = bundleURL.standardizedFileURL.resolvingSymlinksInPath()
                        if pathsSeen.insert(canonical.path).inserted {
                            found.append(canonical)
                        }
                    }
                }
            }
        }
        if scope != nil || found.count <= limit {
            let keys: [URLResourceKey] = [.isDirectoryKey]
            let folders = scope.map { [$0] } ?? [.desktopDirectory, .documentDirectory, .downloadsDirectory]
                .flatMap { manager.urls(for: $0, in: .userDomainMask) }
            var remaining = 15_000
            let deadline = ContinuousClock.now + .milliseconds(700)
            for folder in folders {
                guard let items = manager.enumerator(at: folder, includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                while remaining > 0, ContinuousClock.now < deadline,
                      let item = items.nextObject() as? URL {
                    try Task.checkCancellation()
                    remaining -= 1
                    let name = item.lastPathComponent
                    if (exactMatch(name, query) || (found.count <= limit && name.localizedStandardContains(query))),
                       pathsSeen.insert(item.path).inserted {
                        found.append(item)
                    }
                }
            }
        }
        try Task.checkCancellation()
        found.sort { first, second in
            let a = first.lastPathComponent, b = second.lastPathComponent
            let exactA = exactMatch(a, query)
            let exactB = exactMatch(b, query)
            if exactA != exactB { return exactA }
            let comparison = a.localizedStandardCompare(b)
            return comparison == .orderedSame ? first.path < second.path : comparison == .orderedAscending
        }
        return paths(found.prefix(limit), more: found.count > limit, empty: "没有找到与「\(query)」匹配的文件或文件夹。",
                     title: "文件搜索", detail: query)
    }

    private static func exactMatch(_ name: String, _ query: String) -> Bool {
        name.caseInsensitiveCompare(query) == .orderedSame
    }

    private static func spotlight(_ query: String, scope: URL?, maximum: Int) -> [URL] {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        var arguments = ["-0"]
        if let scope { arguments += ["-onlyin", scope.path] }
        process.arguments = arguments + ["-name", query]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5, execute: timeout)
        let input = output.fileHandleForReading
        defer {
            timeout.cancel()
            if process.isRunning { process.terminate() }
            try? input.close()
        }

        var buffer = Data()
        var exact: [URL] = []
        var partial: [URL] = []
        var bytesRead = 0
        while !Task.isCancelled, exact.count < maximum, bytesRead < 512 * 1024,
              let chunk = try? input.read(upToCount: 16_384), !chunk.isEmpty {
            buffer.append(chunk)
            bytesRead += chunk.count
            while exact.count < maximum, let delimiter = buffer.firstIndex(of: 0) {
                let path = String(data: buffer[..<delimiter], encoding: .utf8)
                buffer.removeSubrange(...delimiter)
                guard let path, path.hasPrefix("/") else { continue }
                let matchesName = exactMatch((path as NSString).lastPathComponent, query)
                guard matchesName || partial.count < maximum, FileManager.default.fileExists(atPath: path) else { continue }
                let item = URL(fileURLWithPath: path).standardizedFileURL
                if matchesName { exact.append(item) }
                else { partial.append(item) }
            }
        }
        return exact + partial.prefix(maximum - exact.count)
    }

    private static func path(_ args: Arguments, _ key: String) throws -> URL {
        guard let path = args[key], !path.utf8.contains(0),
              path.hasPrefix("/") || path.hasPrefix("~/") || path == "~" else {
            throw Failure("请提供完整路径，可从 / 或 ~/ 开始。")
        }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }

    private static func existing(_ item: URL) throws -> URL {
        _ = try FileManager.default.attributesOfItem(atPath: item.path)
        return item
    }

    private nonisolated static func directory(_ item: URL) throws -> URL {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw Failure("找不到可访问的文件夹：\(item.path)")
        }
        return item
    }

    private static func textFile(_ item: URL) throws -> URL {
        let resolved = item.resolvingSymlinksInPath()
        let values = try resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= maximumTextBytes else {
            throw Failure("请选择不超过 2 MB 的普通 UTF-8 文本文件。")
        }
        return resolved
    }

    private static func read(_ url: URL) throws -> (bytes: Data, text: String) {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = try file.read(upToCount: maximumTextBytes + 1) ?? Data()
        guard bytes.count <= maximumTextBytes, !bytes.contains(0), let text = String(data: bytes, encoding: .utf8) else {
            throw Failure("这个文件无法作为 2 MB 以内的 UTF-8 文本读取。")
        }
        return (bytes, text)
    }

    private static func paths(_ items: ArraySlice<URL>, more: Bool, empty: String,
                              title: String, detail: String) -> PiToolResult {
        guard !items.isEmpty else { return .init(text: empty) }
        let rows = items.map { url in
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            return PiriReplyCard.Files.Item(url: url, isDirectory: isDirectory)
        }
        let card = PiriReplyCard.Files(title: title, detail: detail, items: rows, hasMore: more)
        let result = items.map(\.path).joined(separator: "\n") + (more ? "\n还有其他结果，可以缩小范围。" : "")
        return .init(text: result, replyCard: .files(card))
    }

    private static func receipt(_ message: String, _ item: URL) -> PiToolResult {
        .init(text: "\(message)：\(item.path)")
    }
}
