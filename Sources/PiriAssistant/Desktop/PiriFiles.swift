import AppKit
import Foundation

/// Local file operations use filesystem URLs, macOS Finder Bookmark/Alias files, and Finder's file-URL pasteboard format.
enum PiriFiles {
    private enum Action: String {
        case search, list, reveal, open, copy, move, rename, paste, trash
        case finderContext = "finder_context"
        case readText = "read_text"
        case createText = "create_text"
        case editText = "edit_text"
        case createFolder = "create_folder"
        case createShortcut = "create_shortcut"
        case createAlias = "create_alias"
        case createSymlink = "create_symlink"
        case getInfo = "get_info"
        case copyToClipboard = "copy_to_clipboard"
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private struct Arguments: Sendable {
        private let values: [String: String]
        let limit: Int
        let overwrite: Bool

        init(_ input: [String: Any]) {
            values = input.compactMapValues { $0 as? String }
            overwrite = (input["overwrite"] as? Bool) == true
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
    static func handle(_ input: [String: Any], clipboard: NSPasteboard = .general, valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        guard valid(), !Task.isCancelled else { return .init(text: "文件操作已取消。", ok: false) }
        let args = Arguments(input)
        guard let value = args["action"], let action = Action(rawValue: value) else {
            return .init(text: "请指定有效的文件操作。", ok: false)
        }
        do {
            // Allow app-name resolution (`app` or `query` without `/` path) for shortcut, reveal, open, and get_info.
            var resolvedAppTarget: (url: URL, name: String)?
            if [.createShortcut, .createAlias, .createSymlink, .reveal, .open, .getInfo].contains(action),
               (args["path"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let rawApp = (args["app"] ?? args["query"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawApp.isEmpty {
                    let found = try NativeAppControl().resolveURL(named: rawApp)
                    resolvedAppTarget = (found.url, found.name)
                }
            } else if [.createShortcut, .createAlias, .createSymlink].contains(action),
                      let rawPath = args["path"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawPath.isEmpty, !rawPath.hasPrefix("/"), !rawPath.hasPrefix("~") {
                // Model passed an app name like "网易云音乐" into `path` instead of `app`.
                let found = try NativeAppControl().resolveURL(named: rawPath)
                resolvedAppTarget = (found.url, found.name)
            }

            switch action {
            case .finderContext:
                return try await FinderContext.read(limit: args.limit, valid: valid)

            case .reveal, .open, .copyToClipboard:
                let item = try resolvedAppTarget.map { try existing($0.url) } ?? existing(path(args, "path"))
                switch action {
                case .reveal:
                    NSWorkspace.shared.activateFileViewerSelecting([item])
                    return receipt("已请求在 Finder 中定位", item)
                case .open:
                    guard NSWorkspace.shared.open(item) else { throw Failure("macOS 无法打开这个项目。") }
                    return receipt("已请求打开", item)
                default:
                    clipboard.clearContents()
                    guard clipboard.writeObjects([item as NSURL]) else { throw Failure("无法把文件写入剪贴板。") }
                    return receipt("已复制到剪贴板", item)
                }

            case .createShortcut, .createAlias, .createSymlink:
                let targetItem = try resolvedAppTarget.map { try existing($0.url) } ?? existing(path(args, "path"))
                let preferredName = args["new_name"] ?? resolvedAppTarget?.name
                let destString = args["destination"]
                let symbolic = action == .createSymlink
                return try await background {
                    let shortcut = try writeShortcutFile(
                        for: targetItem,
                        preferredName: preferredName,
                        destinationPath: destString,
                        symbolic: symbolic
                    )
                    let card = PiriReplyCard.Files(
                        title: symbolic ? "已创建软链接" : "已创建快捷方式",
                        detail: shortcut.deletingLastPathComponent().path,
                        items: [.init(url: shortcut, isDirectory: false)],
                        hasMore: false
                    )
                    let label = symbolic ? "已创建软链接" : "已创建快捷方式"
                    return .init(text: "\(label)：\(shortcut.path)（指向 \(targetItem.path)）", replyCard: .files(card))
                }

            case .trash:
                let item = try existing(path(args, "path"))
                if item.path.hasPrefix("/System/") || item.path == "/Applications" || item.path == FileManager.default.homeDirectoryForCurrentUser.path {
                    throw Failure("系统目录与用户主目录受保护，不能移入废纸篓。")
                }
                return try await background {
                    var trashedURL: NSURL?
                    try FileManager.default.trashItem(at: item, resultingItemURL: &trashedURL)
                    return .init(text: "已移入废纸篓：\(item.path)")
                }

            case .getInfo:
                let item = try resolvedAppTarget.map { try existing($0.url) } ?? existing(path(args, "path"))
                return try await background { try info(for: item) }

            case .paste:
                let objects = clipboard.readObjects(forClasses: [NSURL.self],
                    options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
                guard !objects.isEmpty else { throw Failure("剪贴板里没有可粘贴的文件。") }
                let destination = try path(args, "destination")
                return try await background { try paste(objects, into: destination) }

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
            let exactOnly = args["match"] == "exact"
            return try search(query, scope: scope, exactOnly: exactOnly, limit: args.limit)
        case .list:
            let folder = try directory(path(args, "path"))
            let listed = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                     options: [.skipsHiddenFiles])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            let maximum = args.limit
            return paths(listed.prefix(maximum), more: listed.count > maximum, empty: "这个文件夹没有可见项目。",
                         title: "文件夹内容", detail: folder.path)
        case .copy, .move:
            let item = try existing(path(args, "path"))
            let destination = try path(args, "destination")
            let target = try transferDestination(destination, for: item)
            try Task.checkCancellation()
            if action == .copy {
                try publishCopy(of: item, to: target)
            } else if try crossesVolumes(from: item, to: target) {
                try publishCopy(of: item, to: target)
                do { try FileManager.default.removeItem(at: item) }
                catch {
                    return .init(text: "已复制到：\(target.path)\n未能移除源项目：\(item.path)\n\(error.localizedDescription)", ok: false)
                }
            } else {
                try FileManager.default.moveItem(at: item, to: target)
            }
            return receipt(action == .copy ? "已复制到" : "已移动到", target)
        case .rename:
            let item = try existing(path(args, "path"))
            guard let name = args["new_name"], !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0) else {
                throw Failure("请提供一个文件名，不含目录。")
            }
            let target = item.deletingLastPathComponent().appendingPathComponent(name)
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: item, to: target)
            return receipt("已改名", target)
        case .createFolder:
            let folder = try path(args, "path")
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return receipt("已创建文件夹", folder)
        case .readText:
            let item = try textFile(path(args, "path"))
            let content = try read(item).text
            return .init(text: "文件内容（资料）\n\(item.path)\n\(content.prefix(12_000))"
                + (content.count > 12_000 ? "\n（只显示前 12,000 个字符）" : ""))
        case .createText:
            let item = try path(args, "path")
            let data = try textData(args, key: "text")
            let parent = try directory(item.deletingLastPathComponent())
            let staged = parent.appendingPathComponent(".piri-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: staged) }
            try data.write(to: staged, options: .withoutOverwriting)
            try Task.checkCancellation()
            if let attributes = try? FileManager.default.attributesOfItem(atPath: item.path) {
                guard args.overwrite else {
                    throw Failure("目标已存在，未覆盖：\(item.path)。要修改原文件可用 edit_text；只有用户明确要替换整个文件时才能覆盖。")
                }
                guard attributes[.type] as? FileAttributeType == .typeRegular else {
                    throw Failure("只能替换普通文件，不能替换文件夹或链接。")
                }
                _ = try FileManager.default.replaceItemAt(item, withItemAt: staged)
            } else {
                try FileManager.default.moveItem(at: staged, to: item)
            }
            return receipt("已创建文件", item)
        case .editText:
            let item = try textFile(path(args, "path"))
            guard let original = args["find"], !original.isEmpty, original.utf8.count <= maximumTextBytes else {
                throw Failure("请提供需要替换的原文。")
            }
            let needle = Data(original.utf8)
            let replacement = try textData(args, key: "text")
            var coordinatorError: NSError?
            var editResult: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: item, options: .forReplacing, error: &coordinatorError) { url in
                editResult = Result {
                    var bytes = try read(url).bytes
                    guard let match = bytes.range(of: needle) else {
                        throw Failure("文件中没有这段原文。请重新读取文件确认内容。")
                    }
                    let remainder = (match.lowerBound + 1)..<bytes.endIndex
                    guard bytes.range(of: needle, in: remainder) == nil else {
                        throw Failure("原文出现多次。请提供包含更多上下文的唯一片段。")
                    }
                    bytes.replaceSubrange(match, with: replacement)
                    guard bytes.count <= maximumTextBytes else { throw Failure("修改后的文本超过 2 MB。") }
                    try Task.checkCancellation()
                    try bytes.write(to: url, options: .atomic)
                }
            }
            if let coordinatorError { throw coordinatorError }
            guard let editResult else { throw Failure("无法取得这个文件的写入权限。") }
            try editResult.get()
            return receipt("已修改文件", item)
        default:
            throw Failure("这个操作需要 Finder 或系统剪贴板。")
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

    static func search(_ query: String, scope: URL?, exactOnly: Bool, limit: Int,
                       localRoots testRoots: [URL]? = nil, scanBudget: Int = 24_000) throws -> PiToolResult {
        let scope = scope?.resolvingSymlinksInPath()
        var found = testRoots == nil ? spotlight(query, scope: scope, maximum: limit + 1) : []
        found = found.filter { item in match(item.lastPathComponent, query: query, exactOnly: exactOnly)
            && (scope.map { directory in
                item.standardizedFileURL.path.hasPrefix(directory.path == "/" ? "/" : directory.path + "/")
            } ?? true) }
        var pathsSeen = Set(found.map(\.path))
        let manager = FileManager.default
        if scope == nil, !exactOnly, testRoots == nil {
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
        let roots = scope.map { [$0] } ?? testRoots ?? defaultSearchRoots(manager)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let deadline = ContinuousClock.now + .milliseconds(900)
        var queue = roots
        var next = 0
        var remaining = scanBudget
        var unavailable = false
        // Breadth-first so an unindexed download a few levels down on an external disk is not
        // starved by a large tree under Desktop or the first mounted volume.
        while next < queue.count, remaining > 0, ContinuousClock.now < deadline, found.count <= limit {
            try Task.checkCancellation()
            let folder = queue[next]
            next += 1
            do {
                var readError = false
                guard let children = manager.enumerator(at: folder, includingPropertiesForKeys: keys,
                          options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants],
                          errorHandler: { _, _ in readError = true; return false }) else {
                    unavailable = true
                    continue
                }
                while remaining > 0, ContinuousClock.now < deadline, found.count <= limit,
                      let item = children.nextObject() as? URL {
                    try Task.checkCancellation()
                    remaining -= 1
                    if match(item.lastPathComponent, query: query, exactOnly: exactOnly),
                       pathsSeen.insert(item.path).inserted {
                        found.append(item)
                    }
                    let values = try? item.resourceValues(forKeys: Set(keys))
                    if values?.isDirectory == true, values?.isPackage != true, values?.isSymbolicLink != true,
                       queue.count < scanBudget {
                        queue.append(item)
                    } else if values == nil {
                        unavailable = true
                    }
                }
                unavailable = unavailable || readError
            }
        }
        let bounded = next < queue.count || remaining == 0 || ContinuousClock.now >= deadline || unavailable
        try Task.checkCancellation()
        found.sort { first, second in
            let a = first.lastPathComponent, b = second.lastPathComponent
            let exactA = exactMatch(a, query)
            let exactB = exactMatch(b, query)
            if exactA != exactB { return exactA }
            let comparison = a.localizedStandardCompare(b)
            return comparison == .orderedSame ? first.path < second.path : comparison == .orderedAscending
        }
        let scopeName = scope?.path ?? "Spotlight、常用目录和已挂载本地磁盘"
        guard !found.isEmpty else {
            let incomplete = bounded ? "（部分目录无法读取，或已达到扫描限额）" : ""
            return .init(text: "未在\(scopeName)的本次搜索中找到「\(query)」\(incomplete)。这不表示文件不存在；可指定具体目录继续查找。")
        }
        let result = paths(found.prefix(limit), more: found.count > limit, empty: "",
                           title: "文件搜索", detail: scopeName)
        var receipt = result
        if bounded && found.count <= limit {
            receipt.text += "\n已返回本次找到的结果；还有目录未检查完。"
        }
        return receipt
    }

    private static func defaultSearchRoots(_ manager: FileManager) -> [URL] {
        let known = [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .downloadsDirectory]
            .flatMap { manager.urls(for: $0, in: .userDomainMask) }
        let keys: [URLResourceKey] = [.volumeIsLocalKey]
        let volumes = (manager.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [])
            .filter { url in
                guard url.pathComponents.count == 3, url.pathComponents[1] == "Volumes",
                      let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
                return values.volumeIsLocal == true
            }
        return known + volumes
    }

    private static func match(_ name: String, query: String, exactOnly: Bool) -> Bool {
        exactMatch(name, query) || (!exactOnly && name.localizedStandardContains(query))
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

    private static func paste(_ items: [URL], into destination: URL) throws -> PiToolResult {
        let folder = try directory(destination)
        let transfers = try items.map { item in
            let source = try existing(item)
            return (source, try transferDestination(folder, for: source))
        }
        let caseSensitive = try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            .volumeSupportsCaseSensitiveNames
        let names = transfers.map { _, target in
            let name = target.lastPathComponent
            return caseSensitive == true ? name : name.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        }
        guard Set(names).count == transfers.count else {
            throw Failure("剪贴板里有同名项目。请分别粘贴到不同文件夹。")
        }
        var completed: [URL] = []
        for (item, target) in transfers {
            do {
                try Task.checkCancellation()
                try publishCopy(of: item, to: target)
                completed.append(target)
            } catch {
                guard !completed.isEmpty else { throw error }
                return .init(text: "已粘贴 \(completed.count) 个项目：\n\(completed.map(\.path).joined(separator: "\n"))\n"
                    + "其余项目未复制。\(error.localizedDescription)", ok: false)
            }
        }
        return .init(text: "已粘贴 \(completed.count) 个项目：\n\(completed.map(\.path).joined(separator: "\n"))")
    }

    /// Finder resolves URLs itself (like Claudex), without changing app focus or using OCR.
    /// Operations that change files take explicit URLs in a separate tool call.
    private enum FinderContext {
        static let worker = DispatchQueue(label: "local.cuet.finder-context", qos: .userInitiated)

        @MainActor static func read(limit: Int, valid: @escaping @MainActor () -> Bool) async throws -> PiToolResult {
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").isEmpty else {
                throw Failure("访达没有运行。可以提供完整文件路径直接处理。")
            }
            try Task.checkCancellation()
            let snapshot: Snapshot = try await withCheckedThrowingContinuation { continuation in
                worker.async {
                    guard DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { valid() } }) else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    continuation.resume(with: Result { try autoreleasepool { try fetch() } })
                }
            }
            try Task.checkCancellation()
            guard valid() else { throw CancellationError() }
            return finderReceipt(folder: snapshot.folder, selection: snapshot.selection,
                                 selectionCount: snapshot.count, limit: limit)
        }

        struct Snapshot: Sendable {
            let folder: String?
            let selection: [String]
            let count: Int
        }

        private static func fetch() throws -> Snapshot {
            let source = """
            with timeout of 3 seconds
                tell application id "com.apple.finder"
                    set folderPath to ""
                    if (count of Finder windows) > 0 then
                        try
                            set folderPath to POSIX path of ((target of front Finder window) as alias)
                        on error number errorNumber
                            if errorNumber is not -1700 and errorNumber is not -1728 then error number errorNumber
                        end try
                    end if
                    set selectedItems to selection
                    set selectedCount to count of selectedItems
                    set selectedPaths to {}
                    set cappedCount to selectedCount
                    if cappedCount > 30 then set cappedCount to 30
                    repeat with i from 1 to cappedCount
                        try
                            set end of selectedPaths to POSIX path of ((item i of selectedItems) as alias)
                        on error number errorNumber
                            if errorNumber is not -1700 and errorNumber is not -1728 then error number errorNumber
                        end try
                    end repeat
                    return {folderPath, selectedPaths, selectedCount}
                end tell
            end timeout
            """
            var error: NSDictionary?
            guard let reply = NSAppleScript(source: source)?.executeAndReturnError(&error),
                  let snapshot = finderPaths(from: reply) else {
                switch error?[NSAppleScript.errorNumber] as? Int {
                case -1743, -1744, -10004:
                    throw Failure("macOS 没有授予访达自动化权限。可到「系统设置 → 隐私与安全性 → 自动化」授权，或提供完整路径直接操作文件。")
                case -1712:
                    throw Failure("访达未及时响应。未更改任何文件。")
                default:
                    throw Failure("访达无法返回当前窗口或选区。可提供完整路径直接操作文件。")
                }
            }
            return .init(folder: snapshot.folder, selection: snapshot.selection, count: snapshot.count)
        }
    }

    static func finderPaths(from reply: NSAppleEventDescriptor) -> (folder: String?, selection: [String], count: Int)? {
        guard let folder = reply.atIndex(1)?.stringValue,
              let selection = reply.atIndex(2),
              let count = reply.atIndex(3)?.int32Value, count >= 0 else { return nil }
        return (folder.isEmpty ? nil : folder,
                (0..<selection.numberOfItems).compactMap { selection.atIndex($0 + 1)?.stringValue },
                Int(count))
    }

    static func finderReceipt(folder: String?, selection: [String], selectionCount: Int, limit: Int) -> PiToolResult {
        func fileURL(_ path: String) -> URL? {
            guard path.hasPrefix("/"), !path.utf8.contains(0) else { return nil }
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        let folder = folder.flatMap(fileURL)
        var seen = Set<String>()
        let selected = selection.compactMap(fileURL).filter { seen.insert($0.path).inserted }
        let shown = Array(selected.prefix(limit))
        let more = selectionCount > shown.count
        let location = folder.map { "访达窗口路径：\($0.path)" } ?? "访达当前没有对应本地路径的窗口。"
        let chosen = shown.isEmpty ? (selectionCount > 0 ? "访达选区没有可用的本地路径。" : "没有选中文件。")
            : "访达选中的文件：\n" + shown.map(\.path).joined(separator: "\n")
        let summary = location + "\n" + chosen + (more && !shown.isEmpty ? "\n还有选中项目未显示。" : "")
        guard !shown.isEmpty else { return .init(text: summary) }
        return .init(text: summary, replyCard: .files(.init(
            title: "访达选区", detail: folder?.path ?? "", items: shown.map { item in
                let isDirectory = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                return .init(url: item, isDirectory: isDirectory)
            }, hasMore: more
        )))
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

    private static func transferDestination(_ destination: URL, for item: URL) throws -> URL {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory)
        let target = exists && isDirectory.boolValue ? destination.appendingPathComponent(item.lastPathComponent) : destination
        let parent = try directory(target.deletingLastPathComponent()).resolvingSymlinksInPath()
        guard (try? FileManager.default.attributesOfItem(atPath: target.path)) == nil else {
            throw Failure("目标已存在：\(target.path)")
        }
        if try item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            var relationship: FileManager.URLRelationship = .other
            try FileManager.default.getRelationship(&relationship, ofDirectoryAt: item.resolvingSymlinksInPath(), toItemAt: parent)
            guard relationship == .other else { throw Failure("目标文件夹在源文件夹里面。") }
        }
        return target
    }

    private static func publishCopy(of item: URL, to target: URL) throws {
        let manager = FileManager.default
        let staged = target.deletingLastPathComponent().appendingPathComponent(".piri-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: staged) }
        try manager.copyItem(at: item, to: staged)
        try Task.checkCancellation()
        try manager.moveItem(at: staged, to: target)
    }

    private static func crossesVolumes(from item: URL, to target: URL) throws -> Bool {
        let key: Set<URLResourceKey> = [.volumeIdentifierKey]
        let source = try item.deletingLastPathComponent().resolvingSymlinksInPath()
            .resourceValues(forKeys: key).volumeIdentifier as? NSObject
        let destination = try target.deletingLastPathComponent().resolvingSymlinksInPath()
            .resourceValues(forKeys: key).volumeIdentifier
        guard let source, let destination else { return false }
        return !source.isEqual(destination)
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

    private static func textData(_ args: Arguments, key: String) throws -> Data {
        guard let text = args[key], text.utf8.count <= maximumTextBytes, !text.utf8.contains(0) else {
            throw Failure("请提供 2 MB 以内的 UTF-8 文本。")
        }
        return Data(text.utf8)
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
