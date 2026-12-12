import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PiKit

/// Claude's quiet surfaces and glyphs, with Percho's shared workspace semantics.
private enum NavigationDrag { static let type = UTType(exportedAs:"local.plaude.session-navigation") }

struct SessionTabsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var dragged: String?
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(store.workspaceSessions) { row in
                        SessionTab(row:row)
                            .id(row.id)
                            .onDrag { dragged = row.id; let provider = NSItemProvider(); provider.registerDataRepresentation(forTypeIdentifier:NavigationDrag.type.identifier,visibility:.ownProcess) { completion in completion(Data(row.id.utf8),nil); return nil }; return provider }
                            .onDrop(of:[NavigationDrag.type],delegate:SessionTabDrop(target:row.id,dragged:$dragged,move:{ id,target in withAnimation(reduced ? nil : .timingCurve(0.2,0,0,1,duration:0.18)) { store.dropWorkspaceSession(id,onto:target) } }))
                    }
                }.padding(.horizontal,2)
            }.scrollIndicators(.hidden)
                .onChange(of:store.sessionID) { _, id in
                    guard let id else { return }
                    withAnimation(reduced ? nil : .easeOut(duration:0.16)) { proxy.scrollTo(id,anchor:.center) }
                }
                .onAppear { if let id = store.sessionID { proxy.scrollTo(id,anchor:.center) } }
        }.frame(height:36).accessibilityLabel("已打开的会话")
    }
}

private struct SessionTab: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hovered = false
    let row: SessionSummary
    private var isCodex: Bool { row.id.hasPrefix("codex:") }
    private var selected: Bool { store.sessionID == row.id && store.page == .conversation }
    var body: some View {
        HStack(spacing:2) {
            Button { Task { await store.openSession(row, duringConnection: isCodex) } } label: {
                HStack(spacing:7) {
                    NavigationSessionGlyph(row:row,size:14)
                    Text(row.title).font(Theme.sans(13, weight: selected ? .medium : .regular)).lineLimit(1).truncationMode(.tail)
                }.padding(.leading,9).padding(.vertical,7).frame(maxWidth:188,alignment:.leading)
            }.buttonStyle(.plain).accessibilityLabel(row.title).accessibilityAddTraits(selected ? [.isSelected] : [])
            Button { Task { await store.removeWorkspaceSession(row.id) } } label: {
                CDSIcon(symbol:"X",size:11).frame(width:22,height:24)
            }.buttonStyle(ReferenceButtonStyle(radius:5)).opacity(hovered || selected ? 1 : 0)
                .accessibilityLabel("从顶栏移出：" + row.title).help("移出已打开的会话")
        }.padding(.trailing,3).foregroundStyle(selected ? Theme.text : Theme.secondary)
            .background(selected ? Theme.hover : hovered ? Theme.hover.opacity(0.65) : .clear,in:RoundedRectangle(cornerRadius:8, style: .continuous))
            .animation(reduced ? nil : AppMotion.hover, value: hovered)
            .animation(reduced ? nil : AppMotion.state, value: selected)
            .onHover { hovered = $0 }
            .contextMenu { NavigationSessionMenu(row:row) }
            .disabled(isCodex ? (store.isLoading || store.isSubmitting) : (store.isLoading || store.isSubmitting || !store.isConnected))
    }
}

struct NavigationSessionMenu: View {
    @EnvironmentObject var store: AppStore
    let row: SessionSummary
    private var isCodex: Bool { row.id.hasPrefix("codex:") }
    var body: some View {
        if isCodex {
            Button("从顶栏移出") { Task { await store.removeWorkspaceSession(row.id) } }
        } else {
            Button("重命名…") { store.renameSession(row) }.disabled(store.busy)
            Button(store.sessionRecords[row.id]?.pinned == true ? "取消置顶" : "置顶") { store.toggleSessionPin(row) }.disabled(store.busy)
            Button("从顶栏移出") { Task { await store.removeWorkspaceSession(row.id) } }
            Divider()
            Button(store.sessionRecords[row.id]?.archived == true ? "取消归档" : "归档") { store.toggleSessionArchive(row) }.disabled(store.busy)
            Button("删除…",role:.destructive) { store.deleteSession(row) }.disabled(store.busy || store.navigationActivity(row.id).running)
        }
    }
}

private struct SessionTabDrop: DropDelegate {
    let target: String
    @Binding var dragged: String?
    let move: (String,String) -> Void
    func validateDrop(info:DropInfo) -> Bool { dragged != nil && info.hasItemsConforming(to:[NavigationDrag.type]) }
    func dropEntered(info:DropInfo) { if let dragged, dragged != target { move(dragged,target) } }
    func dropUpdated(info:DropInfo) -> DropProposal? { DropProposal(operation:.move) }
    func performDrop(info:DropInfo) -> Bool { dragged = nil; return true }
}

private struct NavigationSessionGlyph: View {
    @EnvironmentObject var store: AppStore
    let row: SessionSummary
    var size: CGFloat = 16
    var body: some View {
        let activity = store.navigationActivity(row.id)
        let tint: Color = activity.awaiting ? Theme.clay : activity.running ? Theme.activity : Theme.quiet
        ZStack(alignment:.bottomTrailing) {
            if row.id.hasPrefix("codex:") {
                CodeProviderMark(kind: .codex, size: max(12, size - 1), tint: tint)
            } else {
                CDSIcon(symbol:store.sessionRecords[row.id]?.pinned == true ? "Pin" : store.sessionRecords[row.id]?.isVoiceCallHistory == true ? "Phone" : store.sessionRecords[row.id]?.isCompanionHistory == true ? "Smiley" : store.mode == .chat ? "Chat" : store.navigationProjectPath(row).isEmpty ? "Code" : "Folder",size:size)
                    .foregroundStyle(tint)
            }
            if activity.unread { Circle().fill(Theme.success).frame(width:4,height:4).offset(x:2,y:1) }
        }.accessibilityHidden(true)
    }
}

