import SwiftUI
import AppKit
import PiKit

struct ProjectLibraryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeContentWidth) private var contentWidth
    @Environment(\.plaudeReduceMotion) private var reduced
    @ObservedObject private var notes = LibraryItemMetadata.shared
    @ViewState private var searching = false
    @ViewState private var search = ""
    @ViewState private var sort = "recent"
    @ViewState private var showArchived = false
    @ViewState private var favoritesOnly = false
    @ViewState private var editing: ProjectEditTarget?
    @ViewState private var newProject = false
    @ViewState private var error: String?
    private var projectPaths: [String] {
        var seen = Set<String>()
        return (store.recentWorkspaces + notes.archivedProjectPaths).filter {
            PiRuntime.isUserProject($0) && seen.insert(LibraryItemMetadata.canonicalPath($0)).inserted
        }
    }
    private func title(_ path: String) -> String {
        let name = notes.project(path).displayName
        return name.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : name
    }
    private var projects: [String] {
        let paths = projectPaths
        let order = Dictionary(uniqueKeysWithValues: paths.enumerated().map { ($1, $0) })
        return paths.filter { path in
            let item = notes.project(path)
            return item.archived == showArchived && (!favoritesOnly || item.favorite) &&
                (search.isEmpty || [path, title(path), item.description].contains { $0.localizedCaseInsensitiveContains(search) })
        }.sorted { lhs, rhs in
            let a = notes.project(lhs), b = notes.project(rhs)
            if a.favorite != b.favorite { return a.favorite }
            if sort == "name" { return title(lhs).localizedStandardCompare(title(rhs)) == .orderedAscending }
            return (order[lhs] ?? .max) < (order[rhs] ?? .max)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 8) {
                Text("项目").font(Theme.serif(contentWidth < 600 ? 26 : 30))
                Spacer(minLength: 4)
                IconButton(icon: "Search", label: "搜索项目") { searching.toggle(); if !searching { search = "" } }
                Menu {
                    Picker("项目排序", selection: $sort) { Text("最近使用").tag("recent"); Text("名称").tag("name") }
                    Divider()
                    Toggle("仅显示收藏", isOn: $favoritesOnly)
                    Picker("显示项目", selection: $showArchived) { Text("我的项目").tag(false); Text("已归档").tag(true) }
                } label: { CDSIcon(symbol: "Sort", size: 20).frame(width: 32, height: 32) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .foregroundStyle(Theme.secondary).help("项目排序与筛选").accessibilityLabel("项目排序与筛选")
                Button("新建项目") { newProject = true }
                    .buttonStyle(OriginalLibraryButtonStyle(primary: true)).disabled(store.busy)
            }.frame(minHeight: 40)
            if searching {
                OriginalLibrarySearchField(placeholder: "搜索项目名称、描述或文件夹", text: $search) { search = ""; searching = false }
                    .transition(AppMotion.detail(reduced: reduced))
            }
            if !notes.archivedProjectPaths.isEmpty || showArchived || favoritesOnly {
                HStack(spacing: 8) {
                    projectFilter("我的项目", archived: false)
                    projectFilter("已归档", archived: true)
                    Spacer()
                    if favoritesOnly { Button("显示全部") { favoritesOnly = false }.font(Theme.sans(12)).buttonStyle(MotionButtonStyle()) }
                }
            }
            if let problem = error ?? notes.readError {
                HStack(alignment: .top) {
                    Text(problem).font(Theme.sans(12)).foregroundStyle(Theme.clay).textSelection(.enabled)
                    Spacer(minLength: 0)
                    if error != nil { IconButton(icon: "X", label: "关闭错误") { error = nil } }
                }
            }
            ScrollView {
                if projectPaths.isEmpty {
                    VStack(spacing: 16) {
                        OriginalIllustration(name: "projects", size: 80)
                        Text("准备开始一个项目？").font(Theme.sans(14, weight: .medium)).foregroundStyle(Theme.secondary)
                        Text("选择一个您已经在使用的文件夹")
                            .font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        Button("新建项目") { newProject = true }
                            .buttonStyle(OriginalLibraryButtonStyle()).disabled(store.busy)
                    }.frame(maxWidth: .infinity).padding(.top, 80).padding(.bottom, 48)
                } else if projects.isEmpty {
                    VStack(spacing: 16) {
                        if search.isEmpty {
                            Text(showArchived ? "没有已归档的项目" : favoritesOnly ? "还没有收藏的项目" : "项目都已归档")
                                .font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                            Button(!showArchived && !favoritesOnly ? "查看已归档项目" : "查看我的项目") {
                                if !showArchived && !favoritesOnly { showArchived = true }
                                else { showArchived = false; favoritesOnly = false }
                            }
                                .buttonStyle(OriginalLibraryButtonStyle())
                        } else {
                            OriginalLibraryNoMatches(message: "没有匹配“\(search)”的项目") { search = "" }
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 48)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], spacing: 16) {
                        ForEach(projects, id: \.self) { path in projectCard(path).transition(AppMotion.detail(reduced: reduced)) }
                    }.animation(reduced ? nil : AppMotion.layout, value: projects)
                }
            }
        }.padding(.horizontal, contentWidth < 600 ? 24 : 40).padding(.top, 12).padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.canvas).foregroundStyle(Theme.text)
            .animation(reduced ? nil : AppMotion.layout, value: searching)
            .animation(reduced ? nil : AppMotion.layout, value: showArchived)
            .animation(reduced ? nil : AppMotion.layout, value: favoritesOnly)
            .sheet(isPresented: $newProject) { ProjectCreationSheet() }
            .sheet(item: $editing) { target in
                ProjectDetailsEditor(path: target.path, notes: notes.project(target.path)) { updated in
                    try notes.updateProject(target.path) { $0.displayName = updated.displayName; $0.description = updated.description }
                }
            }
            .onAppear { store.reconcileProjects() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                store.reconcileProjects()
            }
    }
    private func projectFilter(_ label: String, archived: Bool) -> some View {
        Button { showArchived = archived } label: {
            Text(label).font(Theme.sans(13, weight: showArchived == archived ? .medium : .regular))
                .padding(.horizontal, 10).frame(height: 30)
        }.buttonStyle(ReferenceButtonStyle(selected: showArchived == archived))
    }
    private func projectCard(_ path: String) -> some View {
        let item = notes.project(path)
        return ZStack(alignment: .topTrailing) {
            Button { store.useWorkspace(path); store.page = .conversation } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        CDSIcon(symbol: "Projects", size: 24).foregroundStyle(Theme.quiet)
                        if item.favorite { CDSIcon(symbol: "PinFilled", size: 14).foregroundStyle(Theme.quiet) }
                        Spacer(minLength: 28)
                    }
                    Text(title(path)).font(Theme.sans(16, weight: .medium)).lineLimit(1)
                    if !item.description.isEmpty {
                        Text(item.description).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text(path).font(Theme.sans(11)).foregroundStyle(Theme.quiet).lineLimit(2).truncationMode(.middle)
                }.padding(20).frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
                    .contentShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(ReferenceButtonStyle(kind: .contact, radius: 12)).disabled(store.busy)
            Menu { projectActions(path) } label: { CDSIcon(symbol: "DotsVertical", size: 18).frame(width: 28, height: 28) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(10)
                .foregroundStyle(Theme.secondary).accessibilityLabel("\(title(path)) 的更多操作")
        }.contextMenu { projectActions(path) }
    }
    // Original On: star/pin, edit details, archive; rr (offset 36284): archived filter.
    @ViewBuilder private func projectActions(_ path: String) -> some View {
        Button(notes.project(path).favorite ? "取消收藏" : "收藏") { update(path) { $0.favorite.toggle() } }
        Button("编辑详情…") { editing = ProjectEditTarget(path: path) }
        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        Divider()
        if notes.project(path).archived { Button("恢复项目") { update(path) { $0.archived = false } } }
        else { Button("归档…") { requestArchive(path) } }
        Button("删除…", role: .destructive) { requestDelete(path) }
    }
    private func requestArchive(_ path:String) {
        store.presentConfirmation(.init(title:"归档项目？",message:"文件夹、文件和对话均会保留，您可以在“已归档”中恢复。",detail:title(path),confirmLabel:"归档") { _ in
            update(path) { $0.archived=true }
            if let error { throw RPCError(error) }
        })
    }
    private func requestDelete(_ path:String) {
        store.presentConfirmation(.init(title:"删除项目？",message:"项目及其对话会被永久删除，项目文件夹也会从这台电脑移除。此操作无法撤销。",detail:path,confirmLabel:"删除",destructive:true) { _ in
            store.error=nil;await store.deleteProject(path)
            if let error=store.error { throw RPCError(error) }
        })
    }
    private func update(_ path: String, _ change: (inout LibraryItemNotes) -> Void) {
        do { try notes.updateProject(path, change); error = nil }
        catch { self.error = "无法保存项目注释：" + error.localizedDescription }
    }
}

private struct ProjectEditTarget: Identifiable {
    let path: String
    var id: String { path }
}

private struct ProjectDetailsEditor: View {
    @Environment(\.dismiss) private var dismiss
    let path: String
    @ViewState var notes: LibraryItemNotes
    let save: (LibraryItemNotes) throws -> Void
    @ViewState private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("编辑项目详情").font(Theme.sans(20, weight: .semibold))
            VStack(alignment: .leading, spacing: 7) {
                Text("显示名称").font(Theme.sans(13, weight: .medium))
                TextField(URL(fileURLWithPath: path).lastPathComponent, text: $notes.displayName).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("描述").font(Theme.sans(13, weight: .medium))
                TextEditor(text: $notes.description).font(Theme.sans(13)).frame(height: 84)
                    .padding(4).overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 0.7))
            }
            Text("名称与描述只用于项目列表，文件夹名称和 Pi 工作目录保持不变。")
                .font(Theme.sans(12)).foregroundStyle(Theme.secondary)
            Text(path).font(Theme.sans(11, design: .monospaced)).foregroundStyle(Theme.quiet).textSelection(.enabled)
            if let error { Text(error).font(Theme.sans(12)).foregroundStyle(Theme.clay).textSelection(.enabled) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(OriginalLibraryButtonStyle())
                Button("保存") {
                    notes.displayName = notes.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                    notes.description = notes.description.trimmingCharacters(in: .whitespacesAndNewlines)
                    do { try save(notes); dismiss() } catch { self.error = error.localizedDescription }
                }.buttonStyle(OriginalLibraryButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 460).background(Theme.canvas).foregroundStyle(Theme.text)
    }
}
