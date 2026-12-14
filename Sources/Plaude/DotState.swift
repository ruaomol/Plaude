import PiriAssistant
import Foundation
import PiKit

struct DotChannel: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var glyph: String
    var color: DotColor
    var archived = false
    static let main = Self(id: "main", name: "", glyph: "allChannels", color: .clay)
    func title(_ locale: String) -> String {
        id == Self.main.id ? InterfaceLanguage.text("全部消息", locale: locale) : name
    }
    static let glyphs = "mascot bag bolt book box briefcase calendar car chart checklist codeWindow dollarSign edit email folder food gift globe heart home mapPin megaphone movieCamera music palette people plane scales search slides sprout stethoscope".components(separatedBy: " ")
}

enum DotColor: String, Codable, CaseIterable {
    case clay, blue, rose, cactus, heather, gold
    var ink: Int {
        switch self {
        case .clay: 0x953f18
        case .blue: 0x165aa8
        case .rose: 0x99234e
        case .cactus: 0x36684e
        case .heather: 0x654196
        case .gold: 0x805810
        }
    }
    var wash: Int {
        switch self {
        case .clay: 0xf8ded0
        case .blue: 0xc9e2fc
        case .rose: 0xf6c4d7
        case .cactus: 0xcde9d9
        case .heather: 0xe3d6f6
        case .gold: 0xfae8b3
        }
    }
}

// A channel groups independently persisted Pi conversations and task sessions.
// The session ID is the conversation identity; channelID is only membership.
struct DotThread: Codable, Equatable {
    let profile: String
    let channelID: String
    var task: String?
    var stopReason: String?
    var resolved = false
    var cuetJobID: String? = nil
}

struct DotTaskRow: Identifiable {
    enum Phase: String, CaseIterable { case needsInput, working, review, stopped, done }
    let id: String
    let title: String
    let channel: DotChannel
    let phase: Phase
    let updated: String
    var cuet: CuetTask? = nil
}

struct DotState {
    enum Panel { case tasks, make }
    var channels: [DotChannel] = [.main]
    var pending: DotThread?
    var drafts: [String: AppStore.QueuedPrompt] = [:]
    enum BotOrigin {
        case coworker(String, session: String)
        case room(String)
        case page(SidebarPage)
    }
    var botOrigin: BotOrigin?
    var returnChat: SessionSummary?
    var chatDraft: AppStore.QueuedPrompt?
    struct TaskDraft {
        var text = ""
        var files: [Attachment] = []
    }
    var taskDrafts: [String: TaskDraft] = [:]
    var requestedTaskID: String?
    var admitting = false
    var panel: Panel = .tasks
    var panelOpen = true
    var findOpen = false
    var callHistory: CallHistory?
    struct CallHistory: Equatable {
        var channelID: String
        var focusID: String?
    }
    var mascot = "Tofu"
    static let shapes = ["Tofu", "Bean", "Acorn", "Stone", "Flower", "Drop", "Leaf"]
}

extension AppStore {
    var dotThread: DotThread? {
        guard mode == .duet else { return nil }
        let thread = sessionID.flatMap { sessionRecords[$0]?.dot } ?? dot.pending
        return thread?.profile == profile ? thread : nil
    }
    var dotChannel: DotChannel {
        let id = dotThread?.channelID
        return dot.channels.first { $0.id == id } ?? .main
    }
    var duetTaskDraft: DotState.TaskDraft {
        get { dot.taskDrafts[dotChannel.id] ?? .init() }
        set {
            let key = dotChannel.id
            dot.taskDrafts[key] = newValue.text.isEmpty && newValue.files.isEmpty ? nil : newValue
        }
    }
    var dotTitle: String {
        if let task = dotThread?.task { return task }
        if sessionID != nil, !sessionTitle.isEmpty, sessionTitle != "New chat" { return sessionTitle }
        return dotChannel.title(interfaceLocale)
    }

    /// Existing single-channel Pi journals already have the right owner and
    /// channel membership. List their original IDs alongside new sessions; don't
    /// move journals, invent a duplicate, or list backend jobs as conversations.
    func dotConversations(channelID: String? = nil) -> [SessionSummary] {
        let allowed = Set(dot.channels.filter { !$0.archived }.map(\.id))
        return sessionRecords.compactMap { id, record -> SessionSummary? in
            guard record.mode == .duet, record.archived != true,
                  let thread = record.dot, thread.profile == profile,
                  thread.task == nil, thread.cuetJobID == nil,
                  allowed.contains(thread.channelID),
                  channelID == nil || thread.channelID == channelID,
                  !record.isUnsubmittedDuetSession else { return nil }
            return .init(id: id, title: record.title ?? "", cwd: record.cwd, updatedAt: record.updatedAt ?? "")
        }.sorted { lhs, rhs in
            lhs.updatedAt == rhs.updatedAt ? lhs.id < rhs.id : lhs.updatedAt > rhs.updatedAt
        }
    }

    func dotConversationChannel(_ id: String) -> DotChannel? {
        guard let thread = sessionRecords[id]?.dot, thread.profile == profile else { return nil }
        return dot.channels.first { $0.id == thread.channelID }
    }

    var dotTasks: [DotTaskRow] {
        var rows = sessionRecords.compactMap { id, record -> DotTaskRow? in
            guard record.mode == .duet, record.archived != true, let thread = record.dot,
                  thread.profile == profile, let title = thread.task,
                  let channel = dot.channels.first(where: { $0.id == thread.channelID }) else { return nil }
            let status = navigationActivity(id)
            let phase: DotTaskRow.Phase
            if status.awaiting { phase = .needsInput }
            else if status.running { phase = .working }
            else if thread.resolved { phase = .done }
            else if thread.stopReason == "end_turn" { phase = .review }
            else { phase = .stopped }
            return DotTaskRow(id: id, title: title, channel: channel, phase: phase, updated: record.updatedAt ?? "")
        }
        for task in assistant?.tasks ?? [] {
            guard let channel = dot.channels.first(where: { $0.id == task.channel }) else { continue }
            let phase: DotTaskRow.Phase = task.active ? .working : task.resolved ? .done : task.completed ? .review : .stopped
            rows.append(.init(id: task.id, title: task.title, channel: channel, phase: phase,
                              updated: task.updated.ISO8601Format(), cuet: task))
        }
        return rows.sorted { $0.updated != $1.updated ? $0.updated > $1.updated : $0.id < $1.id }
    }

    func showDotPanel(_ panel: DotState.Panel) {
        guard mode == .duet else { return }
        page = .conversation
        dot.callHistory = nil
        dot.panel = panel
        dot.panelOpen = true
    }

    func openDotTask(_ id: String) async {
        guard mode == .duet, canCreateConversation, !hasBlockingDialog, isConnected,
              let record = sessionRecords[id], record.mode == .duet, record.dot?.profile == profile,
              let task = record.dot?.task else { return }
        await openSession(.init(id: id, title: task, cwd: record.cwd, updatedAt: record.updatedAt ?? ""))
        if sessionID == id, let job = potsJobs.first(where: { $0.session == id && $0.unread }) {
            await managePots(job, cancel: false)
        }
    }

    func startDotTask(owner: String, channelID: String) async {
        let source = duetTaskDraft
        let text = source.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mode == .duet, page == .conversation, owner == profile, channelID == dotChannel.id,
              isConnected, !isStarting, canCreateConversation, !hasBlockingDialog,
              !text.isEmpty || !source.files.isEmpty else { return }
        guard !dot.admitting else { return }
        let files = source.files
        let prompt = text.isEmpty ? files[0].url.lastPathComponent : text
        dot.admitting = true
        let accepted = await schedulePots(kind: "dot", target: channelID, owner: owner, text: prompt, files: files)
        guard profile == owner else { return }
        dot.admitting = false
        if accepted, let saved = dot.taskDrafts[channelID], saved.text == source.text, saved.files.map(\.id) == files.map(\.id) {
            dot.taskDrafts[channelID] = nil
        }
    }
}
