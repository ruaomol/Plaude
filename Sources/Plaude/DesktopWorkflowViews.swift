import SwiftUI
import PiKit

struct PlanReviewCard: View {
    @EnvironmentObject var store: AppStore
    @ViewState private var reviewing = false
    private var plan: JSON { store.desktopState["plan"] }
    var body: some View {
        if plan["status"].string == "proposed" {
            HStack(spacing: 10) {
                if store.mode == .bot, let bot = store.activeBot { BotFigure(bot: bot, state: "approval", size: 40) }
                else { CDSIcon(symbol: "ListChecks", size: 18).foregroundStyle(Theme.clay) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("计划已就绪 · 第 \(plan["version"].integer ?? 1) 版").font(Theme.sans(13, weight: .medium))
                    Text("审阅后批准执行，或修改计划").font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                }
                Spacer()
                Button { reviewing = true } label: { Text("审阅计划").padding(.horizontal, 9).padding(.vertical, 7) }.buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8)).disabled(store.busy)
            }.padding(store.mode == .bot ? 9 : 12).background(store.mode == .bot ? Theme.surface : Theme.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: store.mode == .bot ? 12 : 9))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(store.mode == .bot ? Theme.border : Color.clear, lineWidth: 0.5))
                .sheet(isPresented: $reviewing) { PlanReviewSheet().environmentObject(store) }
        }
    }
}

private struct PlanReviewSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ViewState private var editing = false
    @ViewState private var markdown = ""
    private var plan: JSON { store.desktopState["plan"] }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("审阅计划").font(Theme.sans(19, weight: .medium))
                Text("v\(plan["version"].integer ?? 1)").font(Theme.sans(12)).foregroundStyle(Theme.quiet)
                Spacer()
                Button("关闭") { dismiss() }.disabled(store.busy)
            }
            Text(plan["path"].string).font(Theme.sans(11)).foregroundStyle(Theme.quiet).textSelection(.enabled)
            if editing { TextEditor(text: $markdown).font(Theme.sans(13, design: .monospaced)).padding(8).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)) }
            else { ScrollView { MarkdownView(text: plan["markdown"].string, document: true).padding(12) }.background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)) }
            if let error = store.error { Text(error).font(Theme.sans(12)).foregroundStyle(Theme.clay) }
            HStack(spacing: 12) {
                Button("继续规划") { Task { await store.resolvePlan(decision: "rejected"); if store.error == nil { dismiss() } } }.disabled(store.busy)
                Spacer()
                if editing {
                    Button("取消修改") { editing = false }
                    Button("保存新版本") { Task { await store.resolvePlan(decision: "edit", markdown: markdown); if store.error == nil { editing = false } } }.disabled(store.busy || markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button("修改计划") { markdown = plan["markdown"].string; editing = true }.disabled(store.busy)
                    Button("批准并执行") { dismiss(); Task { await store.resolvePlan(decision: "approved") } }.disabled(store.busy).keyboardShortcut(.return)
                }
            }.font(Theme.sans(13))
        }.padding(24).frame(minWidth: 480, idealWidth: 680, maxWidth: 800, minHeight: 420, idealHeight: 620)
            .background(Theme.surface).foregroundStyle(Theme.text).interactiveDismissDisabled(store.busy)
    }
}

