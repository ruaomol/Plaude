import SwiftUI

extension Array where Element == ClawdBackgroundTask {
    var badgeCount: Int { filter { $0.active || (!$0.announced && !$0.callEnded && $0.status != "cancelled") }.count }
}

@MainActor struct ClawdCallTasksButton: View {
    @ObservedObject var tasks: ClawdCallTasks
    let owner: ClawdCallController
    let selected: Bool
    let controlSize: CGFloat
    let action: () -> Void
    var body: some View {
        let count = owner.ownedTasks.badgeCount
        Button(action: action) {
            CallPhoneIcon(.tasks, 18).frame(width: controlSize, height: controlSize)
                .overlay(alignment: .topTrailing) {
                    CallTaskCount(count: count).scaleEffect(0.82).offset(x: 3, y: -3)
                }
        }.buttonStyle(CallPaperButton(selected: selected))
            .help(InterfaceLanguage.text(selected ? "返回通话" : "后台任务"))
            .accessibilityLabel(InterfaceLanguage.text(selected ? "返回通话" : "后台任务"))
            .accessibilityValue(String(count)).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("clawd.call.tasks")
    }
}

struct CallTaskMark: View {
    let item: ClawdBackgroundTask
    @Environment(\.plaudeReduceMotion) private var reduced
    var body: some View {
        Group {
            switch item.status {
            case "completed": CDSIcon(symbol: "Check", size: 16).foregroundStyle(Theme.success)
            case "waiting", "unknown", "error": CDSIcon(symbol: "WarningCircle", size: 17).foregroundStyle(Theme.clay)
            case "cancelled": CDSIcon(symbol: "StopFilled", size: 11).foregroundStyle(CallPaper.quiet)
            default: CallDuetInk(activity: .working, reduced: reduced).frame(width: 24, height: 22)
            }
        }.accessibilityHidden(true)
    }
}

/// One list and one task selection across the full phone and both dock axes.
/// The text companion also uses this shelf to browse its wider task history.
@MainActor struct ClawdCallTaskShelf: View {
    @ObservedObject var tasks: ClawdCallTasks
    var owner: ClawdCallController? = nil
    var layout = ClawdCallPanelLayout.standard
    var maximumHeight: CGFloat? = nil
    @Environment(\.plaudeReduceMotion) private var reduced
    private var items: [ClawdBackgroundTask] { owner?.ownedTasks ?? tasks.items }
    private var detail: ClawdBackgroundTask? { items.first { $0.id == tasks.selectedID } }
    private var motion: Animation? { reduced ? nil : CallPaper.out }
    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }
    var body: some View {
        ZStack {
            if let item = detail {
                taskDetail(item).id(item.deliveryID)
                    .transition(reduced ? .identity : .move(edge: .trailing).combined(with: .opacity))
            } else {
                overview.transition(reduced ? .identity : .opacity.combined(with: .offset(x: -12)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: layout == .standard ? .infinity : nil, alignment: .top)
        .frame(height: layout == .strip ? stripHeight : nil)
        .clipped()
        .animation(motion, value: tasks.selectedID)
        .task { await tasks.refresh() }
    }

    private var stripHeight: CGFloat {
        let content = detail != nil ? 190 : items.isEmpty ? 32 : min(216, CGFloat(items.count) * 73)
        return min(content, maximumHeight ?? 216)
    }

    @ViewState private var filter = "全部任务"
    @ViewState private var searching = false
    @ViewState private var query = ""
    @ViewState private var newestFirst = true
    @ViewState private var expanded = true

    private var results: [ClawdBackgroundTask] {
        let matching = items.filter { item in
            guard !searching || query.isEmpty || item.title.localizedCaseInsensitiveContains(query)
                    || item.result.localizedCaseInsensitiveContains(query) else { return false }
            switch filter {
            case "进行中": return item.active && !item.needsAttention
            case "需要确认": return item.needsAttention
            case "已完成": return item.status == "completed"
            default: return true
            }
        }
        return newestFirst ? matching.reversed() : matching
    }

    private var overview: some View {
        let rows = results
        return VStack(alignment: .leading, spacing: 5) {
            if layout == .standard {
                HStack(spacing: 11) {
                    if searching {
                        TextField(label("搜索任务"), text: $query).textFieldStyle(.plain).font(Theme.sans(15))
                    } else {
                        Menu {
                            ForEach(["全部任务", "进行中", "需要确认", "已完成"], id: \.self) { value in
                                Button(label(value)) { filter = value; expanded = true }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(label(filter)).font(Theme.sans(18, weight: .semibold))
                                CDSIcon(symbol: "CaretDown", size: 12)
                            }.fixedSize()
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        Spacer()
                    }
                    Button { searching.toggle(); query = ""; expanded = true } label: {
                        Group {
                            if searching { CDSIcon(symbol: "X", size: 14) }
                            else { CallPhoneIcon(.search, 18) }
                        }.frame(width: 26, height: 30)
                    }.buttonStyle(CallPaperButton()).accessibilityLabel(label("搜索任务"))
                    Button { newestFirst.toggle() } label: {
                        VStack(spacing: 2.5) {
                            ForEach(0..<3) { n in
                                Capsule().frame(width: CGFloat(13 - 4 * n), height: 1.5)
                            }
                        }.rotationEffect(.degrees(newestFirst ? 0 : 180)).frame(width: 26, height: 30)
                    }.buttonStyle(CallPaperButton()).accessibilityLabel(label("按时间排序"))
                }
                if !rows.isEmpty {
                    Button { withAnimation(motion) { expanded.toggle() } } label: {
                        HStack(spacing: 6) {
                            Text(label(owner == nil ? "后台任务" : "当前通话") + " · " + String(rows.count))
                                .font(Theme.sans(15))
                            CDSIcon(symbol: expanded ? "CaretDown" : "CaretRight", size: 12)
                                .foregroundStyle(CallPaper.quiet)
                        }.frame(height: 25)
                    }.buttonStyle(.plain)
                }
            }
            if rows.isEmpty {
                VStack(spacing: 5) {
                    if layout == .standard { DotDrawing(name: "ObjectChecklist").frame(maxWidth: 88, maxHeight: 88) }
                    Text(label("暂无任务")).font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if expanded {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { item in
                            Button { withAnimation(motion) { tasks.selectedID = item.id } } label: {
                                taskRow(item)
                            }.buttonStyle(ReferenceButtonStyle(radius: 12)).accessibilityIdentifier("clawd.task." + item.id)
                        }
                    }
                }.scrollIndicators(.hidden)
            }
        }
    }

    private func taskRow(_ item: ClawdBackgroundTask) -> some View {
        let completed = item.status == "completed"
        let tint = completed ? Theme.success : item.needsAttention ? Theme.adaptive(0x946900,0xe4b75e)
            : item.active ? Theme.activity : CallPaper.quiet
        return HStack(alignment: .top, spacing: 13) {
            Circle().stroke(tint.opacity(0.24), lineWidth: 1.8)
                .overlay(Circle().trim(from: 0, to: completed ? 0.86 : item.needsAttention ? 0.55 : 0.3)
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round)).rotationEffect(.degrees(-90)))
                .frame(width: 15, height: 15).padding(.top, 3)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: item.title).font(Theme.sans(15, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 3)
                    CallTaskTime(item: item)
                }
                (Text(label(item.statusLabel)).foregroundColor(tint) +
                 Text(verbatim: item.result.isEmpty ? "" : " · " + item.result).foregroundColor(CallPaper.quiet))
                    .font(Theme.sans(14)).lineLimit(1)
            }
        }.padding(.horizontal, 4).padding(.vertical, 9).contentShape(Rectangle())
    }

    private func taskDetail(_ item: ClawdBackgroundTask) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Button { withAnimation(motion) { tasks.selectedID = nil } } label: {
                    CDSIcon(symbol: "CaretLeft", size: 15).frame(width: 28, height: 28)
                }.buttonStyle(CallPaperButton()).callPaper(radius: 14)
                    .accessibilityLabel(label("后台任务")).accessibilityIdentifier("clawd.task.back")
                Text(verbatim: item.title).font(Theme.sans(14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 6) {
                        CallTaskMark(item: item)
                        Text(label(item.statusLabel)).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                    }
                    if let error = tasks.controlErrors[item.id] ?? (item.controlError.isEmpty ? nil : item.controlError) {
                        Text(verbatim: error).font(Theme.sans(12)).foregroundStyle(Theme.clay)
                            .accessibilityIdentifier("clawd.task.stop.error")
                    }
                    if !item.result.isEmpty {
                        Text(verbatim: item.result).font(Theme.sans(14)).lineSpacing(4).textSelection(.enabled)
                    }
                    if let error = tasks.openingError, tasks.openingErrorID == item.id {
                        Text(label(error)).font(Theme.sans(12)).foregroundStyle(Theme.clay)
                            .accessibilityIdentifier("clawd.task.open.error")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.scrollIndicators(.hidden)
            HStack(spacing: 8) {
                if item.active {
                    Button { tasks.stop(item) } label: {
                        Text(label("停止任务")).frame(maxWidth: .infinity, minHeight: 32)
                            .overlay(Capsule(style: .circular).stroke(CallPaper.outline, lineWidth: 1))
                    }.buttonStyle(CallPaperButton()).disabled(item.status == "cancelling")
                        .accessibilityIdentifier("clawd.task.stop")
                }
                Button { tasks.open(item) } label: {
                    HStack(spacing: 5) {
                        if tasks.openingID == item.id { ProgressView().controlSize(.small) }
                        Text(label(item.needsAttention ? "处理确认" : "查看任务"))
                    }.frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(CallPaperButton(primary: true)).disabled(tasks.openingID != nil)
                    .accessibilityIdentifier("clawd.task.open")
            }.font(Theme.sans(13, weight: .medium)).lineLimit(1)
        }.padding(10).callPaper(radius: 18, fill: CallPaper.card, lifted: false)
    }
}

/// Auxiliary controls stay unboxed, including their selected states. Only
/// the central telephone action carries a surface; CDS outlines animate on hover.
struct ClawdCallControlStyle:ButtonStyle {
    var selected=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label.modifier(ClawdCallControlFeedback(selected:selected,pressed:configuration.isPressed))
    }
}

private struct ClawdCallControlFeedback:ViewModifier {
    let selected:Bool
    let pressed:Bool
    @ViewState private var hovered=false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.plaudeReduceMotion) private var reduced
    func body(content:Content)->some View {
        content.contentShape(Rectangle())
            .foregroundStyle(selected || (hovered && enabled) ? Theme.text:Theme.secondary)
            .opacity(enabled ? (pressed ? 0.62:1):0.4)
            .environment(\.cdsIconHovered,enabled && hovered)
            .onHover { hovered=$0 }
            .animation(reduced ? nil:AppMotion.hover,value:hovered)
    }
}

struct ClawdTaskBadge:View {
    let running:Bool
    let reduced:Bool
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    var body:some View {
        TimelineView(.animation(minimumInterval:1/24,paused:reduced || !running)) { time in
            Canvas { context,size in
                let tint = skinState.active.bubbleAccent
                if running {
                    for i in 0..<3 {
                        let phase=reduced ? 0:time.date.timeIntervalSinceReferenceDate*3-Double(i)*0.65
                        let y=size.height/2+(reduced ? 0:sin(phase)*1.2)
                        context.fill(Path(CGRect(x:Double(i)*4,y:y-0.8,width:1.6,height:1.6)),with:.color(tint.opacity(reduced ? 0.65:0.45+(sin(phase)+1)*0.2)))
                    }
                } else {
                    context.fill(Path(ellipseIn:CGRect(x:4,y:1,width:4,height:4)),with:.color(tint))
                }
            }
        }.accessibilityHidden(true)
    }
}

private struct CallTaskTime: View {
    let item: ClawdBackgroundTask
    var body: some View {
        if item.createdAt > 0 {
            let seconds = item.createdAt > 1e12 ? item.createdAt / 1000 : item.createdAt
            Text(Date(timeIntervalSince1970: seconds), style: .relative)
                .font(Theme.sans(12)).foregroundStyle(CallPaper.quiet).lineLimit(1).fixedSize()
        }
    }
}

struct CallMakeShelf: View {
    let items: [ClawdBackgroundTask]
    @Binding var pins: Set<String>
    let open: (ClawdBackgroundTask) -> Void
    private var completed: [ClawdBackgroundTask] {
        items.reversed().filter { $0.status == "completed" && !$0.result.isEmpty }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                section("任务成果", completed)
                section("已置顶", completed.filter { pins.contains($0.deliveryID) })
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.scrollIndicators(.hidden).accessibilityIdentifier("clawd.call.results")
    }

    private func section(_ title: String, _ rows: [ClawdBackgroundTask]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Text(InterfaceLanguage.text(title))
                Text(String(rows.count)).foregroundStyle(CallPaper.quiet)
            }.font(Theme.sans(18, weight: .semibold))
            if !rows.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(rows) { item in
                            tile(item, recent: title == "任务成果" && item.id == rows.first?.id)
                        }
                    }.padding(1)
                }
            }
        }
    }

    private func tile(_ item: ClawdBackgroundTask, recent: Bool) -> some View {
        let pinned = pins.contains(item.deliveryID)
        return Button { open(item) } label: {
            VStack(alignment: .leading, spacing: 7) {
                Text(verbatim: item.title).font(Theme.sans(15, weight: .semibold))
                    .lineLimit(2).frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                HStack(spacing: 6) {
                    CallPhoneIcon(.document, 13).foregroundStyle(Color.blue)
                    CallTaskTime(item: item)
                }.frame(height: 19)
                Text(verbatim: item.result).font(Theme.sans(11)).foregroundStyle(CallPaper.quiet)
                    .lineSpacing(3).lineLimit(4).padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(CallPaper.panel, in: RoundedRectangle(cornerRadius: 11))
            }.multilineTextAlignment(.leading).padding([.horizontal, .top], 12)
                .frame(width: 156, height: 156).background(CallPaper.card)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(recent ? Theme.activity : CallPaper.outline, lineWidth: recent ? 1.7 : 0.8))
        }.buttonStyle(.plain)
            .overlay(alignment: .topTrailing) {
                Button {
                    if pinned { pins.remove(item.deliveryID) } else { pins.insert(item.deliveryID) }
                } label: {
                    CallPhoneIcon(.pin, 14).foregroundStyle(pinned ? Theme.success : CallPaper.quiet)
                        .frame(width: 26, height: 26)
                }.buttonStyle(CallPaperButton()).padding(.top, 51).padding(.trailing, 8)
                    .accessibilityLabel(InterfaceLanguage.text(pinned ? "取消置顶" : "置顶"))
                    .accessibilityIdentifier("clawd.call.pin." + item.id)
            }
    }
}
