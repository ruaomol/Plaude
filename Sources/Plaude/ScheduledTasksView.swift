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

struct ScheduledTasksView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.plaudeWindowSize) private var windowSize
    @ObservedObject var tasks: ScheduledTaskStore
    @ViewState private var query = ""
    @ViewState private var searching = false
    @ViewState private var sort = "next"
    @ViewState private var showSort = false
    @ViewState private var showNew = false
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
          VStack(alignment:.leading,spacing:0) {
                VStack(alignment: .leading, spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        HStack { heading; Spacer(minLength: 16); controls }
                        VStack(alignment: .leading, spacing: 18) { heading; controls }
                    }
                    Text("按时运行，也能随时开始。把想交给 Pi 的事安排好，剩下的交给时间。")
                        .font(Theme.sans(14)).foregroundStyle(Theme.quiet).lineSpacing(5).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                    if store.mode == .bot {
                        Picker("同事", selection: Binding(get: { tasks.profile }, set: { tasks.configure(profile: $0) })) {
                            Text("工作区").tag(store.profile)
                            ForEach(store.activeCoworkers) { bot in Text(bot.name).tag(bot.id) }
                        }.pickerStyle(.menu).frame(maxWidth: 240, alignment: .leading).padding(.top, 14)
                    }
                    if searching {
                        HStack(spacing: 8) {
                            CDSIcon(symbol: "Search", size: 16)
                            TextField("搜索定时任务", text: $query).textFieldStyle(.plain).focused($searchFocused)
                            IconButton(icon: "X", label: "关闭任务搜索") { searching = false; query = "" }
                        }.padding(10).background(Theme.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 9)).padding(.top, 20)
                            .transition(AppMotion.detail(reduced: reduced))
                    }
                }.padding(.horizontal,geometry.size.width < 580 ? 24 : 40).padding(.top,10).padding(.bottom,24)
                    .frame(maxWidth:1060).frame(maxWidth:.infinity,alignment:.topLeading)
            LoadingContentRegion(active:tasks.loading) {
              ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    awakeCard.padding(.top,20)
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
            .sheet(item: $tasks.editor) { draft in ScheduledTaskEditor(tasks: tasks, draft: draft) }
            .sheet(item: $tasks.output) { file in FilePreviewPanel(file: file).environmentObject(store).frame(width: min(680, windowSize.width - 64), height: min(560, windowSize.height - 70)) }
    }
    private var heading: some View { Text("定时任务").font(Theme.serif(28)).fixedSize() }
    private var controls: some View {
        HStack(spacing: 10) {
            IconButton(icon: "Search", label: "搜索定时任务") { searching.toggle(); searchFocused = searching }
            Button { showSort.toggle() } label: {
                HStack(spacing: 5) { Text("排序：").foregroundStyle(Theme.quiet); Text(sort == "next" ? "下次运行" : sort == "name" ? "名称" : "创建时间"); CDSIcon(symbol: "CaretDown", size: 13) }
                    .font(Theme.sans(13)).padding(.horizontal, 11).frame(height: 32)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6))
            }.buttonStyle(MotionButtonStyle()).accessibilityLabel("任务排序").popover(isPresented: $showSort, arrowEdge: .bottom) {
                VStack(spacing: 2) {
                    sortOption("下次运行", value: "next")
                    sortOption("名称", value: "name")
                    sortOption("创建时间", value: "created")
                }.padding(6).frame(width: 170).background(Theme.surface)
                    .onAppear { store.nativeMenuDepth += 1 }.onDisappear { store.nativeMenuDepth = max(0, store.nativeMenuDepth - 1) }
            }
            Button { showNew.toggle() } label: {
                HStack(spacing: 7) { Text("新建任务"); CDSIcon(symbol: "CaretDown", size: 13) }
                    .font(Theme.sans(13, weight: .medium)).padding(.horizontal, 13).frame(height: 32).foregroundStyle(Theme.surface).background(Theme.text, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(MotionButtonStyle()).accessibilityLabel("新建任务").popover(isPresented: $showNew, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Button { showNew = false; create(nil) } label: { CDSLabel(title: "创建定时任务", symbol: "Add", size: 16).font(Theme.sans(13)).frame(maxWidth: .infinity, alignment: .leading).padding(8) }.buttonStyle(SidebarButtonStyle())
                    Divider().padding(.vertical, 4)
                    ForEach(ScheduledTemplate.all) { template in
                        Button { showNew = false; create(template) } label: { CDSLabel(title: template.title, symbol: template.icon, size: 16).font(Theme.sans(13)).frame(maxWidth: .infinity, alignment: .leading).padding(8) }.buttonStyle(SidebarButtonStyle())
                    }
                }.padding(6).frame(width: 200).background(Theme.surface)
                    .onAppear { store.nativeMenuDepth += 1 }.onDisappear { store.nativeMenuDepth = max(0, store.nativeMenuDepth - 1) }
            }
        }
    }
    private func sortOption(_ title: String, value: String) -> some View {
        Button { sort = value; showSort = false } label: {
            HStack { Text(title); Spacer(); if sort == value { CDSIcon(symbol: "Check", size: 13) } }.font(Theme.sans(13)).padding(8).contentShape(Rectangle())
        }.buttonStyle(SidebarButtonStyle())
    }
    private var awakeCard: some View {
        HStack(alignment: .top, spacing: 11) {
            CDSIcon(symbol: "Info", size: 18).foregroundStyle(Theme.secondary)
            VStack(alignment: .leading, spacing: 15) {
                Text("定时任务需要电脑处于唤醒并联网的状态。").font(Theme.sans(14)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    CDSIcon(symbol: "Sun", size: 18)
                    Toggle("保持唤醒", isOn: $tasks.keepAwake).toggleStyle(.switch).controlSize(.small).fixedSize()
                }.font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                if tasks.jobs.contains(where: \.enabled) {
                    Text(tasks.gatewayReady ? "Pi 调度服务已就绪" : "Pi 调度服务连接中…").font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                }
            }
            Spacer(minLength: 0)
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.8))
    }
    private func create(_ template: ScheduledTemplate?) {
        guard tasks.workingID == nil else { return }
        store.catchClawd(); tasks.error = nil
        tasks.editor = ScheduledDraft(name: template?.title ?? "", prompt: template?.prompt ?? "", schedule: template?.schedule ?? "0 9 * * 1-5", workdir: store.workspace)
    }
    private func feedback(_ text: String, failed: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            CDSIcon(symbol: failed ? "WarningCircle" : "CheckCircle", size: 16)
            Text(text).font(Theme.sans(12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { tasks.error = nil; tasks.notice = nil } label: { CDSIcon(symbol: "X", size: 12) }.buttonStyle(MotionButtonStyle())
        }.foregroundStyle(failed ? Theme.clay : Theme.secondary).padding(12).background(failed ? Theme.softClay : Theme.hover, in: RoundedRectangle(cornerRadius: 8))
    }
    private func jobRow(_ job: ScheduledJob) -> some View {
        HStack(spacing: 12) {
            HoverAnimatedIcon(symbol: "Clock", size: 20).foregroundStyle(Theme.quiet)
            Button { tasks.edit(job) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(job.name).font(Theme.sans(15, weight: .medium)); if !job.enabled { Text(job.state == "completed" ? "已完成" : "已暂停").font(Theme.sans(10)).foregroundStyle(Theme.quiet).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.hover, in: Capsule()) } }
                    Text(job.displaySchedule).font(Theme.sans(12)).foregroundStyle(Theme.quiet)
                    if !job.lastError.isEmpty { Text(job.lastError).font(Theme.sans(11)).foregroundStyle(Theme.clay).lineLimit(2) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(MotionButtonStyle())
            if tasks.workingID == job.id { SparkLoadingView(size:16,variant:.action).frame(width:20,height:20) }
            else {
                VStack(alignment: .trailing, spacing: 5) {
                    Text(job.nextRun.isEmpty ? "—" : dateLabel(job.nextRun)).font(Theme.sans(12)).foregroundStyle(Theme.quiet)
                    if !job.lastStatus.isEmpty { Text(job.lastStatus).font(Theme.sans(10)).foregroundStyle(job.lastStatus == "error" ? Theme.clay : Theme.quiet) }
                }.lineLimit(1)
            }
            Menu {
                Button("立即运行") { Task { await tasks.perform("run", job: job) } }.disabled(!job.enabled)
                Button(job.enabled ? "暂停" : "恢复") { Task { await tasks.perform(job.enabled ? "pause" : "resume", job: job) } }
                Button("编辑") { tasks.edit(job) }
                Button("查看最近结果") { tasks.showOutput(job) }
                Divider()
                Button("删除…", role: .destructive) {
                    store.presentConfirmation(.init(title:"删除定时任务？",message:"删除后将停止未来的运行。",detail:job.name,confirmLabel:"删除任务",destructive:true) { _ in
                        await tasks.perform("remove",job:job)
                        if let error=tasks.error { throw RPCError(error) }
                    })
                }
            } label: { CDSIcon(symbol: "DotsHorizontal", size: 18).frame(width: 26, height: 28) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(tasks.workingID != nil).accessibilityLabel("\(job.name) 的任务选项")
        }.padding(.vertical, 16)
    }
    private func dateLabel(_ value: String) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (f.date(from: value) ?? ISO8601DateFormatter().date(from: value))?.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier:store.interfaceLocale))) ?? value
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
                    // cdbc75b4b Zi: 128×64, bottom -20/end 12, origin at
                    // bottom-right, 3° rotation; reveal travels only 8 points.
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

private struct ScheduledTaskEditor: View {
    @ObservedObject var tasks: ScheduledTaskStore
    @ViewState var draft: ScheduledDraft
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plaudeWindowSize) private var windowSize
    private var valid: Bool { !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.schedule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack { Text(draft.jobID == nil ? "新建定时任务" : "编辑定时任务").font(Theme.serif(24)); Spacer(); IconButton(icon: "X", label: "关闭任务编辑") { dismiss() }.disabled(tasks.workingID != nil) }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    field("名称") { TextField("给这件事起个名字", text: $draft.name).textFieldStyle(.roundedBorder) }
                    field("任务内容") { TextEditor(text: $draft.prompt).font(Theme.sans(14)).frame(height: 125).padding(5).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6)) }
                    field("运行时间") {
                        HStack {
                            TextField("例如 0 9 * * 1-5 或 every 2h", text: $draft.schedule).textFieldStyle(.roundedBorder)
                            Menu("常用时间") { ForEach(ScheduledTemplate.all) { template in Button(template.timing) { draft.schedule = template.schedule } } }.fixedSize()
                        }
                        Text("由 Pi 当前时区设置解析。本机时区：\(TimeZone.current.identifier)。支持 Cron、间隔与一次性时间。").font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                    }
                    field("工作目录") { TextField("可选的本地项目路径", text: $draft.workdir).textFieldStyle(.roundedBorder) }
                    Toggle("启用这个任务", isOn: $draft.enabled).toggleStyle(.switch).controlSize(.small)
                    Text("使用 Pi 当前配置的模型。结果保存在本地，不会自动发送邮件或消息。").font(Theme.sans(12)).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
                    if let error = tasks.error { Text(error).font(Theme.sans(12)).foregroundStyle(Theme.clay).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                }
            }
            HStack { Spacer(); Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(tasks.workingID != nil); Button(tasks.workingID == nil ? "保存任务" : "正在保存…") { Task { if await tasks.save(draft) { dismiss() } } }.keyboardShortcut(.defaultAction).disabled(!valid || tasks.workingID != nil) }
        }.padding(25).frame(width: min(550, windowSize.width - 64), height: min(590, windowSize.height - 70)).background(Theme.surface).foregroundStyle(Theme.text)
    }
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View { VStack(alignment: .leading, spacing: 7) { Text(label).font(Theme.sans(13, weight: .medium)); content() } }
}
