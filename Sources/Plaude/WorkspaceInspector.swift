import SwiftUI
import AppKit
import PiKit

struct WorkspaceFile: Identifiable {
    var id: String { url.path }
    var url: URL
    var directory: Bool
}

@MainActor
final class WorkspaceState: ObservableObject {
    @Published var branch = ""
    @Published var status = ""
    @Published var diff = ""
    @Published var additions = 0
    @Published var deletions = 0
    @Published var files: [WorkspaceFile] = []
    @Published var isGit = false
    @Published var loading = false
    @Published var path = ""
    @Published var preview: String?
    @Published var selectedFile: URL?
    @Published var changes: [GitChange] = []
    @Published var changesTruncated = false
    @Published var failure: String?
    @Published var browserDirectories: [String: [WorkspaceBrowserEntry]] = [:]
    @Published var expandedDirectories = Set<String>()
    @Published var fileResults: [WorkspaceBrowserEntry]?
    @Published var searchingFiles = false
    @Published var fileResultsTruncated = false
    private var browserRoot = ""
    private var watchedPaths: [String] = []
    private var watcher: WorkspaceDirectoryWatcher?
    private var watchRefresh: Task<Void, Never>?
    private var lastQuery = ""
    private func watchBrowser(root: String) {
        let paths = ([root] + expandedDirectories.sorted() + [root + "/.git"]).filter { FileManager.default.fileExists(atPath: $0) }
        guard paths != watchedPaths else { return }
        watchedPaths = paths
        watcher = WorkspaceDirectoryWatcher(paths: paths) { [weak self] in
            guard let self else { return }
            self.watchRefresh?.cancel()
            self.watchRefresh = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled, browserRoot == root else { return }
                await refresh(root: root)
                if !lastQuery.isEmpty { await searchFiles(lastQuery, root: root) }
            }
        }
    }
    private var searchEpoch = UUID()
    private var searchTask: Task<(entries: [WorkspaceBrowserEntry], truncated: Bool), Never>?
    var browserRows: [[String: Any]] {
        func payload(_ entry: WorkspaceBrowserEntry) -> [String: Any] {
            var value: [String: Any] = ["absPath": entry.path, "relativePath": entry.relativePath, "name": entry.name, "isDirectory": entry.directory, "depth": entry.depth, "parentIndex": entry.parentIndex, "expanded": entry.expanded]
            if let line = entry.matchLine { value["matchLine"] = line; value["matchText"] = entry.matchText ?? "" }
            return value
        }
        if let fileResults { return fileResults.map(payload) }
        var rows: [WorkspaceBrowserEntry] = []
        func append(_ folder: String, depth: Int, parent: Int) {
            for var entry in browserDirectories[folder] ?? [] {
                entry.depth = depth; entry.parentIndex = parent; entry.expanded = expandedDirectories.contains(entry.path)
                let index = rows.count; rows.append(entry)
                if entry.directory && entry.expanded && depth < 30 { append(entry.path, depth: depth + 1, parent: index) }
            }
        }
        append(browserRoot, depth: 0, parent: -1)
        return rows.map(payload)
    }
    func scopedBrowserFile(_ path: String, root: String) -> URL? { WorkspaceBrowser.scoped(path, root: root) }
    func toggleDirectory(_ path: String, root: String) async {
        guard WorkspaceBrowser.scoped(path, root: root) != nil else { return }
        if expandedDirectories.contains(path) { expandedDirectories.remove(path); watchBrowser(root: root); return }
        let entries = await Task.detached { WorkspaceBrowser.entries(folder: path, root: root) }.value
        guard browserRoot == root else { return }
        browserDirectories[path] = entries; expandedDirectories.insert(path); watchBrowser(root: root)
    }
    func searchFiles(_ query: String, root: String) async {
        lastQuery = query; searchTask?.cancel(); let token = UUID(); searchEpoch = token
        guard !query.isEmpty else { fileResults = nil; searchingFiles = false; fileResultsTruncated = false; return }
        searchingFiles = true
        let task = Task.detached { WorkspaceBrowser.search(query, root: root) }; searchTask = task
        let result = await task.value
        guard searchEpoch == token, browserRoot == root else { return }
        fileResults = result.entries; fileResultsTruncated = result.truncated; searchingFiles = false
    }
    private var epoch = UUID()
    func refresh(root: String, folder: String? = nil) async {
        let token = UUID(); epoch = token; loading = true
        let current = folder ?? root
        let result = await Task.detached { () -> ([WorkspaceFile], Result<GitSnapshot?, Error>) in
            let fm = FileManager.default
            let contents = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: current), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            let ignored: Set<String> = ["node_modules", ".build", "References"]
            let files = contents.filter { !ignored.contains($0.lastPathComponent) }.prefix(150).map { url in
                WorkspaceFile(url: url, directory: (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false)
            }.sorted { lhs, rhs in
                lhs.directory != rhs.directory ? lhs.directory : lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
            }
            return (files, Result { try GitRepository.snapshot(root: root) })
        }.value
        guard epoch == token else { return }
        files = result.0; path = current; loading = false
        if browserRoot != root { browserRoot = root; browserDirectories = [:]; expandedDirectories = []; fileResults = nil; searchTask?.cancel(); searchEpoch = UUID() }
        let folders = [root] + expandedDirectories.sorted()
        let directories = await Task.detached { folders.map { ($0, WorkspaceBrowser.entries(folder: $0, root: root)) } }.value
        guard epoch == token else { return }
        for (folder, entries) in directories { browserDirectories[folder] = entries }
        watchBrowser(root: root)
        switch result.1 {
        case .success(let snapshot):
            failure = nil; isGit = snapshot != nil; branch = snapshot?.branch ?? ""
            changes = snapshot?.changes ?? []; changesTruncated = snapshot?.truncated ?? false
            additions = snapshot?.additions ?? 0; deletions = snapshot?.deletions ?? 0
            status = changes.map { $0.status + " " + $0.path }.joined(separator: "\n")
            diff = "" // individual patches are loaded only when a file is expanded
        case .failure(let error): failure = error.localizedDescription
        }
    }
    func openFile(_ url: URL) {
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 512 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            let data = try Data(contentsOf: url)
            guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
            preview = text; selectedFile = url
        } catch { preview = "Preview unavailable. Open this file in its default app."; selectedFile = url }
    }
}

struct WorkspaceInspector: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var state = WorkspaceState()
    @ViewState private var tab = "Changes"
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                CDSIcon(symbol: "folder").foregroundStyle(Theme.secondary)
                Text(store.workspaceName).font(Theme.sans( 12, weight: .medium)).lineLimit(1)
                Spacer()
                IconButton(icon: "arrow.clockwise", label: "Refresh workspace") { Task { await state.refresh(root: store.workspace) } }.disabled(state.loading)
                IconButton(icon: "arrow.up.forward.square", label: "Reveal folder in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: store.workspace) }
            }.padding(.horizontal, 13).padding(.vertical, 10)
            HStack(spacing: 3) {
                ForEach(["Changes", "Files"], id: \.self) { title in
                    Button { tab = title; state.preview = nil; state.selectedFile = nil } label: {
                        Text(title).font(Theme.sans( 11, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 7)
                            .background(tab == title ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(MotionButtonStyle())
                }
                Spacer()
                if state.loading {
                    let kind: CodeProviderMark.Kind = store.mode == .code
                        ? (store.codeProvider == .codex ? .codex : store.codeProvider == .antigravity ? .antigravity : .pi)
                        : .pi
                    ProviderLoadingView(kind: kind, label: "正在加载", size: 14, delay: 0).frame(width: 16, height: 16)
                }
            }.padding(.horizontal, 13).padding(.bottom, 12)
            Rectangle().fill(Theme.border).frame(height: 0.5)
            if !store.transcript.plan.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PLAN").font(Theme.sans( 9, weight: .semibold)).foregroundStyle(Theme.secondary)
                    ForEach(Array(store.transcript.plan.enumerated()), id: \.offset) { _, entry in
                        Label(entry["content"].string, systemImage: entry["status"].string == "completed" ? "checkmark.circle.fill" : entry["status"].string == "in_progress" ? "circle.lefthalf.filled" : "circle")
                            .font(Theme.sans( 11)).foregroundStyle(entry["status"].string == "completed" ? Theme.secondary : Theme.text)
                    }
                }.padding(16)
                Divider()
            }
            if let preview = state.preview, let file = state.selectedFile {
                HStack {
                    Button { state.preview = nil; state.selectedFile = nil } label: { CDSIcon(symbol: "chevron.left") }.buttonStyle(MotionButtonStyle())
                    Text(file.lastPathComponent).font(Theme.sans( 11)).lineLimit(1)
                    Spacer()
                    IconButton(icon: "arrow.up.forward.square", label: "Open file") {
                        if MarkdownDocumentOpening.supports(file) {
                            if let document = MarkdownDocumentOpening.file(file) { store.presentAttachment(document) }
                        } else { NSWorkspace.shared.open(file) }
                    }
                }.padding(12)
                ScrollView([.vertical, .horizontal]) { SelectableCode(text: preview).padding(14) }
            } else if tab == "Changes" { changes }
            else { files }
            Spacer(minLength: 0)
            Text("Local workspace · \(state.isGit ? state.branch : "No Git repository")")
                .font(Theme.sans( 10)).foregroundStyle(Theme.secondary).lineLimit(1).padding(13)
        }.background(Theme.canvas)
            .task(id: store.workspace) { await state.refresh(root: store.workspace) }
            .onChange(of: store.isRunning) { was, now in if was && !now { Task { await state.refresh(root: store.workspace) } } }
    }
    private var changes: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if !state.isGit {
                    Label("This folder isn’t a Git repository.", systemImage: "arrow.triangle.branch").font(Theme.sans( 12)).foregroundStyle(Theme.secondary).padding(.top, 15)
                } else if state.status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        CDSIcon(symbol: "checkmark.circle", size: 20).foregroundStyle(Theme.success)
                        Text("Working tree is clean").font(Theme.sans( 13, weight: .medium))
                        Text("Changes made by Pi will appear here.").font(Theme.sans( 11)).foregroundStyle(Theme.secondary).lineSpacing(4)
                    }.padding(.top, 18)
                } else {
                    Text("WORKING TREE").font(Theme.sans( 9, weight: .semibold)).foregroundStyle(Theme.secondary)
                    SelectableCode(text: state.status)
                    if !state.diff.isEmpty { Divider(); DiffLines(text: state.diff) }
                    else { Text("Untracked files are listed above. Select Files to inspect their contents.").font(Theme.sans( 11)).foregroundStyle(Theme.secondary).lineSpacing(4) }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var files: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.path != store.workspace {
                Button {
                    let parent = URL(fileURLWithPath: state.path).deletingLastPathComponent().path
                    Task { await state.refresh(root: store.workspace, folder: parent) }
                } label: { Label("Back to parent", systemImage: "arrow.up").font(Theme.sans( 11)).padding(12) }.buttonStyle(MotionButtonStyle())
            }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(state.files) { file in
                        Button {
                            if file.directory {
                                let resolved = file.url.resolvingSymlinksInPath().path
                                let root = URL(fileURLWithPath: store.workspace).resolvingSymlinksInPath().path
                                guard resolved == root || resolved.hasPrefix(root + "/") else { store.error = "This link points outside the current workspace."; return }
                                Task { await state.refresh(root: store.workspace, folder: file.url.path) }
                            } else if let artifact = LocalArtifact(url: file.url) { store.previewFile = artifact }
                        } label: {
                            HStack(spacing: 9) {
                                CDSIcon(symbol: file.directory ? "folder" : "doc.text").foregroundStyle(Theme.secondary).frame(width: 15)
                                Text(file.url.lastPathComponent).font(Theme.sans( 11)).lineLimit(1)
                                Spacer()
                                if file.directory { CDSIcon(symbol: "chevron.right", size: 8).foregroundStyle(Theme.secondary) }
                            }.padding(.horizontal, 12).padding(.vertical, 8)
                        }.buttonStyle(SidebarButtonStyle())
                    }
                }.padding(7)
            }
        }
    }
}

struct DiffLines: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                Text(line).font(Theme.sans( 10, design: .monospaced)).plaudeSelectableText().lineSpacing(2).padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(line.hasPrefix("+") ? Theme.success : line.hasPrefix("-") ? Theme.clay : Theme.text)
                    .background(line.hasPrefix("+") ? Theme.success.opacity(0.06) : line.hasPrefix("-") ? Theme.clay.opacity(0.06) : .clear)
            }
        }
    }
}

/// The original directory subscription is hosted by macOS rather than Electron.
/// Watch only the workspace, visible directories and Git's metadata directory.
private final class WorkspaceDirectoryWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []
    init(paths: [String], changed: @escaping () -> Void) {
        for path in paths {
            let descriptor = Darwin.open(path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .attrib], queue: .main)
            source.setEventHandler(handler: changed)
            source.setCancelHandler { Darwin.close(descriptor) }
            source.resume(); sources.append(source)
        }
    }
    deinit { sources.forEach { $0.cancel() } }
}
