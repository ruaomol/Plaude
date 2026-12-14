import AppKit
import WebKit
import Foundation
import PiKit
@testable import PiriAssistant

@MainActor
func checkNativeFiles() async throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("cuet-files-\(UUID())", isDirectory: true)
    let desktop = root.appendingPathComponent("常用目录", isDirectory: true)
    let volume = root.appendingPathComponent("模拟挂载卷", isDirectory: true)
    let downloads = volume.appendingPathComponent("QQ 文件", isDirectory: true)
    try manager.createDirectory(at: desktop, withIntermediateDirectories: true)
    try manager.createDirectory(at: downloads, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    let name = "fixture-已下载.zip"
    let expected = downloads.appendingPathComponent(name)
    let nearMatch = desktop.appendingPathComponent(name + ".part")
    try Data("fixture".utf8).write(to: expected)
    try Data().write(to: nearMatch)

    let discover = try PiriFiles.search(name, scope: nil, exactOnly: true, limit: 5,
                                        localRoots: [desktop, volume])
    precondition(discover.ok && discover.text.contains(expected.path) && !discover.text.contains(nearMatch.path))
    let absent = try PiriFiles.search(name, scope: desktop, exactOnly: true, limit: 5, localRoots: [])
    precondition(absent.ok && absent.text.contains(desktop.resolvingSymlinksInPath().path)
        && absent.text.contains("这不表示文件不存在"))
    let bounded = try PiriFiles.search(name, scope: nil, exactOnly: true, limit: 5,
                                       localRoots: [desktop, volume], scanBudget: 1)
    precondition(bounded.text.contains("扫描限额"))
    print("PASS exact file search falls back to unindexed mounted roots, with honest scoped and incomplete results")

    let selection = NSAppleEventDescriptor.list()
    for (index, value) in [name, expected.path, expected.path].enumerated() {
        selection.insert(.init(string: value), at: index + 1)
    }
    let reply = NSAppleEventDescriptor.list()
    reply.insert(.init(string: downloads.path), at: 1)
    reply.insert(selection, at: 2)
    reply.insert(.init(int32: 2), at: 3)
    let context = PiriFiles.finderPaths(from: reply)!
    let foundContext = PiriFiles.finderReceipt(folder: context.folder, selection: context.selection,
                                               selectionCount: context.count, limit: 1)
    precondition(foundContext.ok && foundContext.text.contains(expected.path) && foundContext.text.contains("未显示"))
    if case let .files(card) = foundContext.replyCard {
        precondition(card.items.map(\.url.path) == [expected.path] && card.hasMore)
    } else { preconditionFailure("Finder selection lacked its file URLs") }

    let toolbox = DesktopToolbox()
    toolbox.desktopEnabled = { true }
    let mixedRequest = "在 QQ 音乐查看我的歌单，同时列出下载文件"
    precondition(PiriMusicRouting.desktopPlaylistPlayer(in: mixedRequest) == .qq)
    let fileResult = await toolbox.handle("local_files", ["action": "list", "path": downloads.path],
                                          owner: UUID(), request: mixedRequest,
                                          musicPlayer: .qq, valid: { true })
    precondition(fileResult.ok && fileResult.text.contains(expected.path))
    let text = downloads.appendingPathComponent("编辑样例.txt")
    func operation(_ name: String, _ args: [String: Any] = [:]) async -> PiToolResult {
        var arguments = args
        arguments["action"] = name
        arguments["path"] = text.path
        return await PiriFiles.handle(arguments, valid: { true })
    }
    let created = await operation("create_text", ["text": "原文"])
    precondition(created.ok)
    let rejected = await operation("create_text", ["text": "不能静默替换"])
    let unchanged = try String(contentsOf: text, encoding: .utf8)
    precondition(!rejected.ok && unchanged == "原文")
    let revised = await operation("edit_text", ["find": "原文", "text": "修改后"])
    let updated = try String(contentsOf: text, encoding: .utf8)
    precondition(revised.ok && updated == "修改后")
    print("PASS Finder receipt preserves exact file URLs, native listing ignores music routing, and text edits never clobber by default")
    try await checkCuetJobArtifacts(under: root)
}

@MainActor
private func checkCuetJobArtifacts(under root: URL) async throws {
    let fm = FileManager.default
    let owner = root.appendingPathComponent("artifact-owner", isDirectory: true)
    let jobID = UUID().uuidString
    let job = owner.appendingPathComponent("CuetProjects").appendingPathComponent(jobID, isDirectory: true)
    try fm.createDirectory(at: job, withIntermediateDirectories: true)
    let htmlURL = job.appendingPathComponent("index.html")
    let cssURL = job.appendingPathComponent("paper.css")
    let screenshot = job.appendingPathComponent("screenshot.png")
    let spoofed = job.appendingPathComponent("fake.png")
    let outside = root.appendingPathComponent("outside.txt")
    try Data("private fixture".utf8).write(to: outside)
    try fm.linkItem(at: outside, to: job.appendingPathComponent("hard.txt"))
    try fm.createSymbolicLink(at: job.appendingPathComponent("symlink.txt"), withDestinationURL: outside)
    try fm.createSymbolicLink(at: job.appendingPathComponent("outside-folder"), withDestinationURL: root)
    try Data("h1 { color: rgb(11, 22, 33) }".utf8).write(to: cssURL)
    try Data("<script>alert(1)</script>".utf8).write(to: spoofed)
    let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: 0, bitsPerPixel: 0)!
    try canvas.representation(using: .png, properties: [:])!.write(to: screenshot)
    let html = """
    <meta http-equiv="Content-Security-Policy" content="default-src *">
    <link rel="stylesheet" href="paper.css">
    <h1 id="title">Static fixture</h1>
    <img src="https://remote.invalid/pixel.png">
    <script>document.getElementById('title').textContent='script ran';</script>
    """
    try Data(html.utf8).write(to: htmlURL)

    let rows = CuetJobArtifacts.inspect(profileDirectory: owner, jobID: jobID)
    precondition(Set(rows.map(\.relativePath)) == ["index.html", "paper.css", "screenshot.png", "fake.png"], "Observed: \(rows.map(\.relativePath)), in \(job.path)")
    let item = rows.first { $0.relativePath == "index.html" }!
    var revealed: [URL] = []
    func access(_ file: CuetJobArtifact, _ preview: Bool, scope: String = jobID) -> CuetJobArtifactAccess {
        CuetJobArtifacts.access(file, preview: preview, from: rows, profileDirectory: owner, jobID: scope) {
            revealed.append($0)
        }
    }
    guard case .revealed = access(item, false), revealed == [htmlURL],
          case .unavailable = access(item, false, scope: UUID().uuidString),
          case .image = access(rows.first { $0.relativePath == "screenshot.png" }!, true),
          case .unavailable = access(rows.first { $0.relativePath == "fake.png" }!, true),
          case .html(let page) = access(item, true) else {
        preconditionFailure("typed artifact dispatch failed")
    }
    precondition(page.files["paper.css"]?.mime == "text/css" && page.files["screenshot.png"]?.mime == "image/png"
                 && page.files["fake.png"] == nil && page.files["hard.txt"] == nil)
    try Data("replacement".utf8).write(to: htmlURL, options: .atomic)
    guard case .unavailable = access(item, false), revealed.count == 1 else {
        preconditionFailure("stale manifest row accepted replacement")
    }

    // Offscreen WebKit instance; no user windows, external network or servers.
    let coordinator = CuetStaticArtifactPage.Coordinator(page: page)
    let web = CuetStaticArtifactPage.makeWebView(coordinator)
    let deadline = ContinuousClock.now + .seconds(8)
    var verified = false
    let probe = """
    (() => {
      const title = document.getElementById('title');
      if (!title || document.readyState !== 'complete') return null;
      return [title.textContent, getComputedStyle(title).color,
        performance.getEntriesByType('resource').some(x => x.name.includes('remote.invalid'))];
    })()
    """
    while ContinuousClock.now < deadline, !verified {
        if let values = (try? await web.evaluateJavaScript(probe)) as? [Any], values.count == 3 {
            verified = values[0] as? String == "Static fixture" && values[1] as? String == "rgb(11, 22, 33)"
                && values[2] as? Bool == false
        }
        if !verified { try await Task.sleep(for: .milliseconds(60)) }
    }
    precondition(verified, "offline static HTML preview did not render safe local CSS without scripts or remote resources")
    print("PASS Cuet artifact inspections reject links and changed identity, dispatch verified Finder/image actions, and render offline HTML+CSS without active content")
}
