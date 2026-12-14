import SwiftUI
import PiKit
import PiriAssistant

extension PotsJob {
    var statusKey: String {
        switch status {
        case "done": "已完成"
        case "failed": "失败"
        case "review": "需要核对执行结果"
        case "cancelled": "已取消"
        case "scheduled": "已安排"
        default: "工作中"
        }
    }
}

struct PotsScheduleButton: View {
    @EnvironmentObject private var store: AppStore
    let kind: String
    let target: String
    @ViewState private var visible = false
    @ViewState private var prompt = ""
    @ViewState private var when = Date.now
    @ViewState private var timing = 0
    @ViewState private var changesOnly = true
    @ViewState private var admitting = false
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    var body: some View {
        let owner = store.profile
        let rows = store.potsJobs.filter { $0.kind == kind && $0.target == target }
        IconButton(icon: "Clock", label: "后台任务") {
            when = Date.now.addingTimeInterval(3600)
            visible.toggle()
        }
        .accessibilityIdentifier("pots." + kind + ".schedule")
        .popover(isPresented: $visible, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text(ui("后台任务")).font(Theme.sans(15, weight: .semibold))
                TextField(ui("要我帮你做什么？"), text: $prompt, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(2...6).padding(10)
                    .background(Theme.hover, in: RoundedRectangle(cornerRadius: 9))
                Picker(ui("时间"), selection: $timing) {
                    Text(ui("现在")).tag(0)
                    Text(ui("指定时间")).tag(1)
                    Text(ui("每天")).tag(2)
                    Text(ui("工作日")).tag(3)
                }.pickerStyle(.segmented).labelsHidden()
                if timing != 0 {
                    DatePicker(ui("开始时间"), selection: $when, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                }
                if timing >= 2 {
                    Toggle(ui("仅在结果变化时提醒"), isOn: $changesOnly).toggleStyle(.checkbox)
                }
                HStack {
                    Text(ui("需要确认时会提醒你")).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                    Spacer()
                    Button(ui(timing == 0 ? "开始" : "安排")) {
                        let value = prompt
                        let weekdays = timing == 3
                        let date = timing == 0 ? Date.now : CuetSchedule.first(when, weekdays: weekdays)
                        let daily = timing >= 2
                        admitting = true
                        Task {
                            if await store.schedulePots(kind: kind, target: target, owner: owner, text: value, at: date, daily: daily, weekdays: weekdays, changesOnly: changesOnly) {
                                prompt = ""
                                visible = false
                            }
                            admitting = false
                        }
                    }.buttonStyle(.borderedProminent).disabled(admitting || !store.isConnected ||
                        prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || timing != 0 && when <= Date.now)
                }
                if let message = store.potsError { Text(ui(message)).foregroundStyle(Theme.clay) }
                if !rows.isEmpty {
                    Divider()
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(rows) { job in PotsRow(job: job) }
                        }
                    }.frame(height: min(230, CGFloat(rows.count) * 56))
                }
            }.padding(16).frame(width: 346).font(Theme.sans(13))
        }.onChange(of: target) { _, _ in visible = false; prompt = "" }
    }
}

struct PotsRow: View {
    @EnvironmentObject private var store: AppStore
    let job: PotsJob
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    var body: some View {
        HStack(spacing: 8) {
            Button { Task { await store.revealPots(job) } } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(job.title).lineLimit(1).font(Theme.sans(13, weight: .medium))
                    HStack(spacing: 5) {
                        if job.active { DotProgress() }
                        Text(ui(job.status == "running" && store.navigationActivity(job.session).awaiting ? "需要确认" : job.statusKey))
                        if job.status == "scheduled" || !job.cron.isEmpty {
                            Text(job.at, format: .dateTime.month().day().hour().minute())
                            if !job.cron.isEmpty { Text(ui(job.cron.hasSuffix(" 1-5") ? "工作日" : "每天")) }
                        }
                    }.foregroundStyle(Theme.secondary).font(Theme.sans(11))
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(job.session.isEmpty)
            CuetJobAmendButton(job: job)
            IconButton(icon: job.active ? "StopCircle" : "X", label: job.active ? "停止" : "移除任务") {
                Task { await store.managePots(job, cancel: true) }
            }
        }.frame(minHeight: 50)
    }
}

/// An immutable editor target. A channel/profile switch invalidates the form;
/// a run transition is resolved by the host against the same owned job ID.
struct CuetJobAmendButton: View {
    @EnvironmentObject private var store: AppStore
    let job: PotsJob
    @ViewState private var target: Target?
    @ViewState private var text = ""
    @ViewState private var submitting = false
    @ViewState private var failed = false
    @FocusState private var focused: Bool

    enum Mode: Equatable {
        case amend, resume
        static func resolve(_ job: PotsJob) -> Self? {
            guard job.fromCuet, job.kind == "dot", job.cron.isEmpty else { return nil }
            if ["scheduled", "starting", "offered", "running"].contains(job.status) { return .amend }
            if ["done", "review", "failed", "cancelled"].contains(job.status), !job.session.isEmpty { return .resume }
            return nil
        }
    }

    private struct Target: Equatable {
        let owner: String
        let channel: String
        let id: String
        let mode: Mode
    }

    private func ui(_ text: String) -> String { InterfaceLanguage.text(text, locale: store.interfaceLocale) }
    private func key(_ mode: Mode) -> String { mode == .amend ? "追加要求" : "继续这项任务" }

    var body: some View {
        if let mode = Mode.resolve(job) {
            IconButton(icon: "Edit", label: key(mode)) {
                target = .init(owner: store.profile, channel: job.target, id: job.id, mode: mode)
                failed = false
            }.disabled(submitting).accessibilityIdentifier("duet.task.amend")
                .popover(isPresented: Binding(get: { target != nil }, set: { if !$0 && !submitting { target = nil } }),
                         arrowEdge: .trailing) {
                    if let target {
                        editor(target).onAppear { focused = true }
                    }
                }
                .onChange(of: store.profile) { _, _ in clearEditor() }
                .onChange(of: store.dotChannel.id) { _, _ in clearEditor() }
        }
    }

    private func editor(_ target: Target) -> some View {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 11) {
            Text(ui(key(target.mode))).font(Theme.sans(15, weight: .semibold))
            Text(job.title).font(Theme.sans(12)).foregroundStyle(Theme.secondary).lineLimit(2)
            TextField(ui("只写这次要补充的内容…"), text: $text, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(3...7).padding(10).focused($focused).disabled(submitting)
                .background(Theme.hover, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityIdentifier("duet.task.amend.input")
            if failed {
                Text(ui("没有收到受理回执，内容仍保留在这里。请先核对原任务。"))
                    .foregroundStyle(Theme.clay).font(Theme.sans(12))
            }
            HStack {
                Spacer()
                Button(ui("取消")) { self.target = nil }.keyboardShortcut(.cancelAction).disabled(submitting)
                Button(ui(target.mode == .amend ? "发送补充" : "继续")) {
                    guard !submitting, !failed, self.target == target else { return }
                    submitting = true
                    Task { @MainActor in
                        let accepted = await store.amendCuetJob(id: target.id, channel: target.channel,
                            owner: target.owner, request: request, resume: target.mode == .resume)
                        guard self.target == target, target.owner == store.profile else { return }
                        submitting = false
                        if accepted { clearEditor() } else { failed = true }
                    }
                }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(submitting || failed || request.isEmpty || request.utf16.count > 8192)
                    .accessibilityIdentifier("duet.task.amend.send")
            }
        }.font(Theme.sans(13)).padding(16).frame(width: 320)
            .onChange(of: text) { _, _ in failed = false }
    }

    private func clearEditor() {
        target = nil
        text = ""
        submitting = false
        failed = false
    }
}

// Resolve the live controls in the window's coordinate space. Captions and
// expanded history change their height without changing the call identity.
struct CallNoticeAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Local, in-app task notices only. Decisions still belong to their session.
struct PotsAttention: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var expanded = false
    var callBottom: CGFloat = 0

    /// Preserve scheduler order within each group. A pending question takes
    /// priority over a completed job, even when that job has a newer date.
    static func queue(_ jobs: [PotsJob], dismissed: Set<String>, current: String?,
                      awaiting: (String) -> Bool) -> [PotsJob] {
        var requests = [PotsJob](), results = [PotsJob]()
        for job in jobs where !dismissed.contains(job.token) {
            if job.status == "running", !job.session.isEmpty, job.session != current, awaiting(job.session) {
                requests.append(job)
            } else if job.unread {
                results.append(job)
            }
        }
        return requests + results
    }

    private struct Notice {
        let token: String, session: String, title: String, owner: String, status: String
        let badge: Bool
        let job: PotsJob?
        let completion: WorkspaceCompletion?
        init(_ job: PotsJob, owner: String) {
            self.job = job; self.owner = owner; completion = nil
            token = job.token; session = job.session; title = job.title
            status = job.active ? "需要确认" : job.statusKey
            badge = job.kind == "dot"
        }
        init(_ result: WorkspaceCompletion) {
            completion = result; job = nil
            token = result.token; session = result.session; title = result.title
            owner = result.mode == .code ? "Plaude Code" : "Plaude"
            status = "已完成"; badge = true
        }
    }

    private var notices: [Notice] {
        guard !store.hasBlockingDialog, !store.showSettings, !store.showSearch else { return [] }
        return Self.queue(store.potsJobs, dismissed: store.potsDismissed, current: store.sessionID) {
            store.navigationActivity($0).awaiting
        }.map { job in
            let owner = job.kind == "dot" ? "Duet" : store.botCoworkers.first { $0.id == job.target }?.name ?? "Bot"
            return Notice(job, owner: owner)
        } + store.workspaceCompletions.map(Notice.init)
    }
    private var arrival: AnyTransition {
        if reduced { return .identity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: -14)).combined(with: .scale(scale: 0.975, anchor: .top))
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.32)),
            removal: .opacity.combined(with: .offset(y: -7)).animation(.easeOut(duration: 0.15)))
    }
    var body: some View {
        let jobs = notices
        let open = expanded && jobs.count > 1
        let visible = open ? jobs : Array(jobs.prefix(1))
        VStack(alignment: .trailing, spacing: 6) {
            if visible.count > 3 {
                ScrollView { cards(visible) }.frame(height: 260)
            } else {
                cards(visible)
                    .background(alignment: .bottom) {
                        if !open && jobs.count > 1 {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Theme.surface)
                                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border, lineWidth: 0.5) }
                                .frame(height: 34).padding(.horizontal, 8).offset(y: 4)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }
            if jobs.count > 1 {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 5) {
                        Text(InterfaceLanguage.text(open ? "收起" : "展开更多", locale: store.interfaceLocale))
                        if !open { Text("+\(jobs.count - 1)").monospacedDigit() }
                        CDSIcon(symbol: open ? "CaretUp" : "CaretDown", size: 12)
                    }.font(Theme.sans(12, weight: .medium)).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 11).frame(height: 26)
                        .background(Theme.surface, in: Capsule())
                        .overlay { Capsule().strokeBorder(Theme.border, lineWidth: 0.5) }
                }.buttonStyle(.plain).accessibilityIdentifier("pots.attention.expand")
                    .transition(reduced ? .identity : .opacity)
            }
        }
        .frame(maxWidth: 350, alignment: .trailing)
        .padding(.top, max(store.conversationVoice == nil ? 52 : 68, callBottom + 8)).padding(.horizontal, 16)
        .animation(reduced ? nil : AppMotion.panel, value: jobs.map(\.token))
        .animation(reduced ? nil : AppMotion.panel, value: open)
        .onChange(of: jobs.count) { _, count in if count < 2 { expanded = false } }
    }

    private func cards(_ jobs: [Notice]) -> some View {
        VStack(spacing: 7) {
            ForEach(jobs, id: \.token) { job in
                notice(job).transition(arrival)
            }
        }
    }

    private func notice(_ job: Notice) -> some View {
        let state = InterfaceLanguage.text(job.status, locale: store.interfaceLocale)
        let owner = job.owner, isDot = job.badge
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return HStack(alignment: .top, spacing: 5) {
            Button {
                Task {
                    if let result = job.completion { await store.revealWorkspaceResult(result) }
                    else if let job = job.job { await store.revealPots(job) }
                }
            } label: {
                HStack(alignment: .top, spacing: 11) {
                    Group {
                        if isDot, let badge = DotArtwork.notificationBadge {
                            DuetNotificationAvatar(artwork: badge)
                        } else if !isDot {
                            CDSIcon(symbol: "Clock", size: 19)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .foregroundStyle(Theme.secondary)
                                .background(Theme.hover, in: RoundedRectangle(cornerRadius: 11))
                        }
                    }.frame(width: 36, height: 36)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(owner).font(Theme.sans(13, weight: .semibold))
                            Text(state).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                            Spacer(minLength: 0)
                            // job.at is the NEXT firing for recurring jobs. Never
                            // label that, or an old restored result, as "now".
                            let stamp = store.sessionRecords[job.session]?.updatedAt
                            if let date = job.completion?.date ?? stamp.flatMap({ try? Date($0, strategy: .iso8601) }), date <= .now {
                                TimelineView(.periodic(from: .now, by: 60)) { tick in
                                    Text(tick.date.timeIntervalSince(date) < 60
                                         ? InterfaceLanguage.text("刚刚", locale: store.interfaceLocale)
                                         : date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))
                                        .font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                                }
                            }
                        }.lineLimit(1)
                        Text(job.title).font(Theme.sans(13)).lineLimit(2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.foregroundStyle(Theme.text).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(job.session.isEmpty || !store.canCreateConversation)
                .accessibilityIdentifier("pots.attention.open." + job.token)
            Button {
                if let result = job.completion { store.dismissWorkspaceResult(result); return }
                guard let job = job.job, store.potsJobs.contains(job) else { return }
                if job.active { store.potsDismissed.insert(job.token) }
                else { Task { await store.managePots(job, cancel: false) } }
            } label: {
                CDSIcon(symbol: "X", size: 14).frame(width: 24, height: 24).contentShape(Rectangle())
            }.buttonStyle(ReferenceButtonStyle()).foregroundStyle(Theme.secondary)
                .accessibilityLabel(InterfaceLanguage.text("关闭", locale: store.interfaceLocale))
                .accessibilityIdentifier("pots.attention.close." + job.token)
        }.padding(.leading, 13).padding(.trailing, 9).padding(.vertical, 12)
            .background(Theme.surface, in: shape)
            .overlay { shape.strokeBorder(Theme.border, lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.09), radius: 12, y: 4)
            .accessibilityElement(children: .contain).accessibilityIdentifier("pots.attention")
            .task(id: job.token) {
                guard let result = job.completion else { return }
                do { try await Task.sleep(for: .seconds(7)) } catch { return }
                store.dismissWorkspaceResult(result)
            }
    }
}
