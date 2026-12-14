import AppKit
import SwiftUI
import PiKit

struct ScheduledTemplate: Identifiable {
    var id: String
    var title: String
    var detail: String
    var timing: String
    var schedule: String
    var icon: String
    var prompt: String
    static let all: [Self] = [
        .init(id: "brief", title: "每日简报", detail: "汇总日程、重要消息，以及今天值得关注的事。", timing: "工作日 08:00", schedule: "0 8 * * 1-5", icon: "SunHorizon", prompt: "根据已连接并获授权的数据源，整理今日简报：今天的日程、重要未读消息与待办事项。简洁分点，标明信息来源；无法访问的数据请明确说明。"),
        .init(id: "inbox", title: "收件箱整理", detail: "分类重要邮件，为紧急消息准备回复草稿。", timing: "工作日 08:00", schedule: "0 8 * * 1-5", icon: "Mailbox", prompt: "使用已授权的邮件连接器，分类新收到的邮件，列出紧急事项并准备回复草稿。不要发送、删除或移动邮件。没有邮件连接器时明确说明。"),
        .init(id: "meeting", title: "会前准备", detail: "提前梳理参会人、背景与议程，开会更从容。", timing: "工作日 08:00", schedule: "0 8 * * 1-5", icon: "Calendar", prompt: "根据已授权的日历和文档，整理今天会议的参会人、背景和议程，给出简短会前提纲。标明缺失信息。"),
        .init(id: "review", title: "每周回顾", detail: "把这一周的进展、收获和待办好好整理一下。", timing: "周五 16:00", schedule: "0 16 * * 5", icon: "Checklist", prompt: "阅读工作目录内本周的项目变更和记录，整理本周进展、问题与下周待办。只读，不修改文件。"),
        .init(id: "ideas", title: "灵感补给", detail: "从行业新鲜事中，发现几个值得展开的选题。", timing: "周一 09:00", schedule: "0 9 * * 1", icon: "Lightbulb", prompt: "检索人工智能行业最近一周的动态，给出五个有新意的内容选题。附原始来源链接，区分事实与观点。"),
        .init(id: "monitor", title: "关注一个话题", detail: "持续留意感兴趣的话题、关键词与最新动态。", timing: "每天 09:00", schedule: "0 9 * * *", icon: "Binoculars", prompt: "检索人工智能开源工具的新进展，整理最近一天值得关注的变化并附来源；没有明显变化时简要说明。")
    ]
}

/// Custom warm-ink pill toggle styled for Claude's paper surface (zero system blue tint).
struct ClaudeTaskToggle: View {
    let label: String
    @Binding var isOn: Bool
    var disabled = false
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hovered = false

    var body: some View {
        Button {
            guard !disabled else { return }
            let next = !isOn
            if reduced {
                isOn = next
            } else {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) { isOn = next }
            }
            ClaudeUIAudio.shared.play(next ? .toggleOn : .toggleOff)
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(isOn ? Theme.text : Theme.hover.opacity(hovered ? 1.55 : 1.25))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(isOn ? Color.clear : Theme.border.opacity(0.95), lineWidth: 0.65)
                    )
                Circle()
                    .fill(isOn ? Theme.canvas : Theme.surface)
                    .shadow(color: .black.opacity(0.14), radius: 1.5, y: 0.8)
                    .frame(width: 15, height: 15)
                    .padding(2.5)
            }
            .frame(width: 35, height: 20)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.45 : 1)
        .onHover { hovered = $0 }
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "已开启" : "已关闭")
        .accessibilityAddTraits(.isButton)
    }
}

struct ScheduledTasksView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.plaudeWindowSize) private var windowSize
    @ObservedObject var tasks: ScheduledTaskStore
    @ViewState private var query = ""
    @ViewState private var searching = false
    @ViewState private var sort = "next"
    @FocusState private var searchFocused: Bool
    private var visible: [ScheduledJob] {
        tasks.jobs.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.prompt.localizedCaseInsensitiveContains(query) }.sorted {
            if sort == "name" { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if sort == "created" { return $0.raw["created_at"].string > $1.raw["created_at"].string }
            let a = $0.nextRun.isEmpty ? "~" : $0.nextRun, b = $1.nextRun.isEmpty ? "~" : $1.nextRun
            return a < b
        }
    }
    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        HStack { heading; Spacer(minLength: 16); controls }
                        VStack(alignment: .leading, spacing: 18) { heading; controls }
                    }
                    Text("按时运行，也能随时开始。把想交给 Pi 的事安排好，剩下的交给时间。")
                        .font(Theme.sans(14)).foregroundStyle(Theme.quiet).lineSpacing(5).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                    if store.mode == .bot {
                        let activeProfileName = tasks.profile == store.profile
                            ? "工作区"
                            : (store.activeCoworkers.first { $0.id == tasks.profile }?.name ?? tasks.profile)
                        let items: [ReferenceMenuItem] =
                            [.init(id: store.profile, title: "工作区", symbol: "Home", checked: tasks.profile == store.profile)]
                            + store.activeCoworkers.map { bot in
                                .init(id: bot.id, title: bot.name, checked: tasks.profile == bot.id, avatar: .coworker(bot))
                            }
                        ReferenceMenuButton(accessibilityLabel: "选择同事", items: items, minimumWidth: 200, kind: .secondary, radius: 8) { choice in
                            tasks.configure(profile: choice)
                        } label: {
                            HStack(spacing: 6) {
                                Text("归属：").foregroundStyle(Theme.quiet)
                                Text(activeProfileName).foregroundStyle(Theme.text)
                                CDSIcon(symbol: "CaretDown", size: 12).foregroundStyle(Theme.quiet)
                            }
                            .font(Theme.sans(13))
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                        }
                        .padding(.top, 14)
                    }
                    if searching {
                        HStack(spacing: 8) {
                            CDSIcon(symbol: "Search", size: 16).foregroundStyle(Theme.quiet)
                            TextField("搜索定时任务", text: $query).textFieldStyle(.plain).font(Theme.sans(13.5)).focused($searchFocused)
                            IconButton(icon: "X", label: "关闭任务搜索") {
                                searching = false; query = ""
                                store.playInterfaceCue(.panelClose)
                            }
                        }
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.9), lineWidth: 0.65))
                        .padding(.top, 18)
                        .transition(AppMotion.detail(reduced: reduced))
                    }
                }.padding(.horizontal, geometry.size.width < 580 ? 24 : 40).padding(.top, 10).padding(.bottom, 24)
                    .frame(maxWidth: 1060).frame(maxWidth: .infinity, alignment: .topLeading)
                LoadingContentRegion(active: tasks.loading) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            awakeCard.padding(.top, 20)
                            if let error = tasks.error { feedback(error, failed: true).padding(.top, 14) }
                            if let notice = tasks.notice { feedback(notice, failed: false).padding(.top, 14) }
                            if !tasks.loading && tasks.jobs.isEmpty {
                                VStack(spacing: 24) {
                                    StopwatchDrawing().stroke(Theme.text, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                                        .background(StopwatchBody().fill(Theme.hover)).frame(width: 84, height: 92)
                                    Text("还没有定时任务").font(Theme.sans(14)).foregroundStyle(Theme.quiet)
                                }.frame(maxWidth: .infinity).padding(.vertical, 62)
                            } else {
                                VStack(spacing: 0) {
                                    ForEach(visible) { job in
                                        VStack(spacing: 0) { jobRow(job); Divider().opacity(0.5) }
                                            .transition(AppMotion.detail(reduced: reduced))
                                    }
                                    if visible.isEmpty { Text("没有找到相关任务").font(Theme.sans(14)).foregroundStyle(Theme.quiet).padding(40) }
                                }.padding(.vertical, 24).animation(reduced ? nil : AppMotion.layout, value: visible.map(\.id))
                            }
                            WaveDivider().stroke(Theme.border, lineWidth: 1.2).frame(height: 5).padding(.bottom, 44)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: geometry.size.width < 620 ? 1 : 2), spacing: 16) {
                                ForEach(ScheduledTemplate.all) { template in
                                    ScheduledTemplateCard(template: template) { create(template) }
                                }
                            }
                        }.padding(.horizontal, geometry.size.width < 580 ? 24 : 40).padding(.bottom, 40)
                            .frame(maxWidth: 1060).frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
        }.animation(reduced ? nil : AppMotion.layout, value: searching)
            .task { await tasks.refresh() }
            .sheet(item: $tasks.output) { file in FilePreviewPanel(file: file).environmentObject(store).frame(width: min(680, windowSize.width - 64), height: min(560, windowSize.height - 70)) }
    }

    private var heading: some View { Text("定时任务").font(Theme.serif(28)).fixedSize() }

    private var controls: some View {
        HStack(spacing: 10) {
            IconButton(icon: "Search", label: "搜索定时任务") {
                searching.toggle(); searchFocused = searching
                store.playInterfaceCue(searching ? .panelOpen : .panelClose)
            }
            let sortItems: [ReferenceMenuItem] = [
                .init(id: "next", title: "下次运行", checked: sort == "next"),
                .init(id: "name", title: "名称", checked: sort == "name"),
                .init(id: "created", title: "创建时间", checked: sort == "created")
            ]
            ReferenceMenuButton(accessibilityLabel: "任务排序", items: sortItems, minimumWidth: 170, kind: .secondary, radius: 8) { choice in
                sort = choice
            } label: {
                HStack(spacing: 5) {
                    Text("排序：").foregroundStyle(Theme.quiet)
                    Text(sort == "next" ? "下次运行" : sort == "name" ? "名称" : "创建时间")
                    CDSIcon(symbol: "CaretDown", size: 13)
                }
                .font(Theme.sans(13)).padding(.horizontal, 11).frame(height: 32)
            }
            let newItems: [ReferenceMenuItem] =
                [.init(id: "__blank__", title: "创建空白定时任务", symbol: "Add"), .divider]
                + ScheduledTemplate.all.map { .init(id: $0.id, title: $0.title, description: $0.timing, symbol: $0.icon) }
            ReferenceMenuButton(accessibilityLabel: "新建任务", items: newItems, minimumWidth: 224, kind: .primary, radius: 8) { choice in
                if choice == "__blank__" { create(nil) }
                else if let template = ScheduledTemplate.all.first(where: { $0.id == choice }) { create(template) }
            } label: {
                HStack(spacing: 7) { Text("新建任务"); CDSIcon(symbol: "CaretDown", size: 13) }
                    .font(Theme.sans(13, weight: .medium)).padding(.horizontal, 13).frame(height: 32).foregroundStyle(Theme.canvas)
            }
        }
    }

    private var awakeCard: some View {
        HStack(alignment: .top, spacing: 11) {
            CDSIcon(symbol: "Info", size: 18).foregroundStyle(Theme.secondary)
            VStack(alignment: .leading, spacing: 14) {
                Text("定时任务需要电脑处于唤醒并联网的状态。").font(Theme.sans(14)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    CDSIcon(symbol: "Sun", size: 17)
                    Text("保持唤醒").font(Theme.sans(13.5, weight: .medium)).foregroundStyle(Theme.text)
                    ClaudeTaskToggle(label: "保持唤醒", isOn: $tasks.keepAwake)
                }.foregroundStyle(Theme.secondary)
                if tasks.jobs.contains(where: \.enabled) {
                    Text(tasks.gatewayReady ? "Pi 调度服务已就绪" : "Pi 调度服务连接中…").font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                }
            }
            Spacer(minLength: 0)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border, lineWidth: 0.7))
    }

    private func create(_ template: ScheduledTemplate?) {
        guard tasks.workingID == nil else { return }
        store.catchClawd(); tasks.error = nil
        tasks.editor = ScheduledDraft(name: template?.title ?? "", prompt: template?.prompt ?? "", schedule: template?.schedule ?? "0 9 * * 1-5", workdir: store.workspace)
    }

    private func feedback(_ text: String, failed: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            CDSIcon(symbol: failed ? "WarningCircle" : "CheckCircle", size: 16)
            Text(text).font(Theme.sans(12)).plaudeSelectableText().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { tasks.error = nil; tasks.notice = nil } label: { CDSIcon(symbol: "X", size: 12) }.buttonStyle(MotionButtonStyle())
        }.foregroundStyle(failed ? Theme.clay : Theme.secondary).padding(12).background(failed ? Theme.softClay.opacity(0.55) : Theme.hover, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func jobRow(_ job: ScheduledJob) -> some View {
        let items: [ReferenceMenuItem] = [
            .init(id: "run", title: "立即运行", symbol: "ArrowClockwise", enabled: job.enabled),
            .init(id: job.enabled ? "pause" : "resume", title: job.enabled ? "暂停" : "恢复", symbol: job.enabled ? "StopCircle" : "Clock"),
            .init(id: "edit", title: "编辑", symbol: "Edit"),
            .init(id: "output", title: "查看最近结果", symbol: "File"),
            .divider,
            .init(id: "remove", title: "删除…", symbol: "Trash", destructive: true)
        ]
        return HStack(spacing: 12) {
            HoverAnimatedIcon(symbol: "Clock", size: 20).foregroundStyle(Theme.quiet)
            Button { tasks.edit(job) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(job.name).font(Theme.sans(15, weight: .medium))
                        if !job.enabled {
                            Text(job.state == "completed" ? "已完成" : "已暂停")
                                .font(Theme.sans(10)).foregroundStyle(Theme.quiet)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Theme.hover, in: Capsule())
                        }
                    }
                    Text(job.displaySchedule).font(Theme.sans(12)).foregroundStyle(Theme.quiet)
                    if !job.lastError.isEmpty { Text(job.lastError).font(Theme.sans(11)).foregroundStyle(Theme.clay).lineLimit(2) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(MotionButtonStyle())
            if tasks.workingID == job.id {
                SparkLoadingView(size: 16, variant: .action).frame(width: 20, height: 20)
            } else {
                VStack(alignment: .trailing, spacing: 5) {
                    Text(job.nextRun.isEmpty ? "—" : dateLabel(job.nextRun)).font(Theme.sans(12)).foregroundStyle(Theme.quiet)
                    if !job.lastStatus.isEmpty { Text(job.lastStatus).font(Theme.sans(10)).foregroundStyle(job.lastStatus == "error" ? Theme.clay : Theme.quiet) }
                }.lineLimit(1)
            }
            ReferenceMenuButton(accessibilityLabel: "\(job.name) 的任务选项", items: items, minimumWidth: 184) { action in
                switch action {
                case "run", "pause", "resume":
                    Task { await tasks.perform(action, job: job) }
                case "edit":
                    tasks.edit(job)
                case "output":
                    tasks.showOutput(job)
                case "remove":
                    store.presentConfirmation(.init(title: "删除定时任务？", message: "删除后将停止未来的运行。", detail: job.name, confirmLabel: "删除任务", destructive: true) { _ in
                        await tasks.perform("remove", job: job)
                        if let error = tasks.error { throw RPCError(error) }
                    })
                default: break
                }
            } label: {
                CDSIcon(symbol: "DotsHorizontal", size: 18).frame(width: 28, height: 28)
            }
            .disabled(tasks.workingID != nil)
        }.padding(.vertical, 16)
    }

    private func dateLabel(_ value: String) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (f.date(from: value) ?? ISO8601DateFormatter().date(from: value))?.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: store.interfaceLocale))) ?? value
    }
}

private struct ScheduledTemplateCard: View {
    let template: ScheduledTemplate
    var action: () -> Void
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewState private var hovered = false
    @FocusState private var focused: Bool
    private var previewVisible: Bool { hovered || focused }
    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(ScheduledPreviewPalette.alpha1)
                    CDSIcon(symbol: previewVisible ? "Add" : template.icon, size: 20)
                }.frame(width: 36, height: 36).foregroundStyle(Theme.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(template.title).font(Theme.sans(14, weight: .medium)).lineLimit(1)
                    Text(template.detail).font(Theme.sans(14)).foregroundStyle(Theme.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 7) { CDSIcon(symbol: "Clock", size: 14); Text(template.timing).font(Theme.sans(12)) }.foregroundStyle(Theme.quiet).padding(.top, 3)
                }
            }.padding(8).frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
                .background(hovered ? ScheduledPreviewPalette.alpha1 : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottomTrailing) {
                    ScheduledTemplatePreview(kind: template.id).frame(width: 128, height: 64)
                        .rotationEffect(.degrees(3), anchor: .bottomTrailing)
                        .offset(x: -12, y: previewVisible ? 20 : 28).opacity(previewVisible ? 1 : 0)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }.clipShape(RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).focused($focused).onHover { hovered = $0 }
            .overlay { if focused { RoundedRectangle(cornerRadius: 8).stroke(ScheduledPreviewPalette.accent, lineWidth: 1).allowsHitTesting(false) } }
            .animation(reduceMotion ? nil : .timingCurve(0, 0, 0.58, 1, duration: 0.15), value: previewVisible)
    }
}

private struct StopwatchBody: Shape {
    func path(in r: CGRect) -> Path { Path(ellipseIn: CGRect(x: r.width * 0.08, y: r.height * 0.15, width: r.width * 0.84, height: r.height * 0.78)) }
}
private struct StopwatchDrawing: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); let w = r.width, h = r.height
        p.move(to: CGPoint(x: w * 0.35, y: h * 0.16)); p.addLine(to: CGPoint(x: w * 0.35, y: h * 0.11)); p.addLine(to: CGPoint(x: w * 0.33, y: h * 0.11)); p.addLine(to: CGPoint(x: w * 0.33, y: h * 0.04)); p.addLine(to: CGPoint(x: w * 0.65, y: h * 0.04)); p.addLine(to: CGPoint(x: w * 0.65, y: h * 0.11)); p.addLine(to: CGPoint(x: w * 0.61, y: h * 0.11)); p.addLine(to: CGPoint(x: w * 0.61, y: h * 0.16))
        p.move(to: CGPoint(x: w * 0.48, y: h * 0.16)); p.addCurve(to: CGPoint(x: w * 0.51, y: h * 0.93), control1: CGPoint(x: -w * 0.07, y: h * 0.15), control2: CGPoint(x: -w * 0.06, y: h * 0.96)); p.addCurve(to: CGPoint(x: w * 0.48, y: h * 0.16), control1: CGPoint(x: w * 1.06, y: h * 0.94), control2: CGPoint(x: w * 1.02, y: h * 0.16))
        p.move(to: CGPoint(x: w * 0.49, y: h * 0.26)); p.addLine(to: CGPoint(x: w * 0.49, y: h * 0.55)); p.addLine(to: CGPoint(x: w * 0.7, y: h * 0.44)); return p
    }
}
private struct WaveDivider: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); p.move(to: CGPoint(x: 0, y: r.midY))
        for x in stride(from: CGFloat(0), through: r.width, by: 12) { p.addCurve(to: CGPoint(x: min(x + 12, r.width), y: r.midY), control1: CGPoint(x: x + 4, y: -2), control2: CGPoint(x: x + 8, y: r.height + 2)) }
        return p
    }
}

// MARK: - Genuine Claude Desktop 5.11492.5 CDS Dialog Host

/// Thin native host for Claude Desktop's real @desktop/ui Dialog, TextInput,
/// TextArea, SegmentedControl, Menu, Switch, and Button components.
/// ScheduledTaskStore remains the single source of truth for draft, saving, and errors.
struct ScheduledTaskEditorOverlay: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var tasks: ScheduledTaskStore
    let windowSize: CGSize
    @ViewState private var mounted = false
    @ViewState private var visible = false
    @ViewState private var pickedWorkdir = ""
    @ViewState private var pickedWorkdirRevision = 0

    private var presented: Bool { tasks.editor != nil }

    private var snapshot: [String: Any] {
        var editorPayload: [String: Any] = [
            "open": presented,
            "saving": tasks.workingID != nil,
            "error": tasks.error ?? "",
            "pickedWorkdir": pickedWorkdir,
            "pickedWorkdirRevision": pickedWorkdirRevision
        ]
        if let draft = tasks.editor {
            editorPayload["draft"] = [
                "id": draft.id.uuidString,
                "jobID": draft.jobID as Any,
                "name": draft.name,
                "prompt": draft.prompt,
                "schedule": draft.schedule,
                "workdir": draft.workdir,
                "enabled": draft.enabled
            ]
        }
        return [
            "scene": "scheduledEditor",
            "sessionID": "scheduled:" + tasks.profile,
            "locale": store.interfaceLocale,
            "scheduledEditor": editorPayload
        ]
    }

    var body: some View {
        Group {
            if mounted || presented {
                CodePanelWebSurface(snapshot: snapshot, onAction: handleAction, desktopReference: true)
                    .ignoresSafeArea()
                    .opacity(visible ? 1 : 0)
                    .allowsHitTesting(visible)
                    .accessibilityHidden(!visible)
            }
        }
        .task(id: presented) {
            if presented {
                mounted = true
                visible = true
            } else {
                try? await Task.sleep(for: .milliseconds(260))
                if !Task.isCancelled && !presented {
                    visible = false
                }
            }
        }
        .onChange(of: presented) { _, open in
            if open {
                pickedWorkdir = ""
                pickedWorkdirRevision = 0
            }
            store.playInterfaceCue(open ? .panelOpen : .panelClose)
        }
    }

    private func handleAction(_ action: String, _ value: String) {
        switch action {
        case "scheduledClose":
            guard tasks.workingID == nil else { return }
            tasks.editor = nil

        case "scheduledChooseFolder":
            guard tasks.workingID == nil else { return }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            let current = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !current.isEmpty {
                panel.directoryURL = URL(fileURLWithPath: current)
            }
            store.playInterfaceCue(.panelOpen)
            if panel.runModal() == .OK, let url = panel.url {
                pickedWorkdir = url.path
                pickedWorkdirRevision += 1
                store.playInterfaceCue(.menuSelect)
            }

        case "scheduledCue":
            switch value {
            case "workspaceTab": store.playInterfaceCue(.workspaceTab)
            case "softTap": store.playInterfaceCue(.softTap)
            case "toggleOn": store.playInterfaceCue(.toggleOn)
            case "toggleOff": store.playInterfaceCue(.toggleOff)
            case "menuOpen": store.playInterfaceCue(.menuOpen)
            case "menuSelect": store.playInterfaceCue(.menuSelect)
            default: break
            }

        case "scheduledSave":
            guard tasks.workingID == nil,
                  var current = tasks.editor,
                  let data = value.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["id"] as? String == current.id.uuidString else { return }
            current.name = (object["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            current.prompt = (object["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            current.schedule = (object["schedule"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            current.workdir = (object["workdir"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            current.enabled = object["enabled"] as? Bool ?? true
            let draftToSave = current
            Task {
                let ok = await tasks.save(draftToSave)
                store.playInterfaceCue(ok ? .installed : .errorSoft)
            }

        default:
            break
        }
    }
}
