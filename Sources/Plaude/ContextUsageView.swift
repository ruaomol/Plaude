import SwiftUI
import PiKit

struct ContextUsageAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>?
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}
struct ContextUsageView: View {
    @EnvironmentObject var store: AppStore
    private var used: Int { store.transcript.usedTokens }
    private var size: Int { store.transcript.contextSize }
    private var ratio: Double { size > 0 ? min(1, max(0, Double(used) / Double(size))) : 0 }
    private var tint: Color { ratio >= 0.9 ? Theme.clay : ratio >= 0.75 ? Color.orange : Color(hex: 0x2d7be8) }
    var body: some View {
        Button {
            store.showModelPicker = false; store.showEffortPicker = false; store.showApprovalPicker = false
            store.showContextUsage.toggle()
        } label: {
            ZStack {
                // Original SVG: 12 × 12, radius 5, stroke 2. Includes the stroke
                // within the glyph bounds, unlike a SwiftUI Circle().stroke().
                Circle().inset(by: 1).stroke(Theme.text.opacity(0.1), lineWidth: 2)
                if ratio > 0 { Circle().inset(by: 1).trim(from: 0, to: ratio).stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90)) }
            }.frame(width: 12, height: 12).frame(width: 20, height: 24).contentShape(Rectangle())
        }.buttonStyle(ReferenceButtonStyle(expanded: store.showContextUsage)).fixedSize().layoutPriority(2)
            .anchorPreference(key: ContextUsageAnchorKey.self, value: .bounds) { $0 }
            .help(size > 0 ? "上下文已使用 \(Int(ratio * 100))%" : "Context window")
            .accessibilityLabel(size > 0 ? "上下文已使用 \(Int(ratio * 100))%，\(used) / \(size) tokens" : "上下文用量：0")
    }
}

struct ContextUsageLayer: View {
    @EnvironmentObject var store: AppStore
    let anchor: Anchor<CGRect>
    @ViewState private var snapshot: ContextUsageSnapshot?
    @ViewState private var expanded = false
    @ViewState private var fetching = false
    @ViewState private var failure: String?
    @ViewState private var stale = false
    @FocusState private var keyboardFocus: Bool
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { store.showContextUsage = false }
                AnchoredPopoverSurface(anchor: geometry[anchor]) {
                    ContextUsageDetails(snapshot: snapshot, expanded: $expanded, fetching: fetching, failure: failure, stale: stale)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.focusable().focused($keyboardFocus).onAppear { keyboardFocus = true }
            .onExitCommand { store.showContextUsage = false }
            .task(id: store.sessionID) {
                snapshot = store.lastContextReport.map(ContextUsageSnapshot.init)
                stale = snapshot != nil
                guard let id = store.sessionID else { return }
                repeat {
                    fetching = true
                    do {
                        let value = try await store.client.contextReport(sessionID: id)
                        guard !Task.isCancelled, store.sessionID == id else { return }
                        if (value["context_max"].integer ?? 0) > 0 {
                            snapshot = ContextUsageSnapshot(value); stale = false
                            store.rememberContextReport(value, session: id)
                        }
                        failure = nil
                    } catch { failure = error.localizedDescription }
                    fetching = false
                    if !store.isRunning { break }
                    try? await Task.sleep(for: .seconds(3))
                } while !Task.isCancelled
            }
    }
}
private struct ContextUsageDetails: View {
    @EnvironmentObject var store: AppStore
    let snapshot: ContextUsageSnapshot?
    @Binding var expanded: Bool
    let fetching: Bool
    let failure: String?
    let stale: Bool
    private let colors: [Color] = [Color(hex: 0x2d7be8), Color(hex: 0xf36e36), Color(hex: 0x15b283), Color(hex: 0xf4a300), Color(hex: 0xe872a1), Color(hex: 0xb6b8a9)]
    private var size: Int { snapshot?.maximum ?? store.transcript.contextSize }
    private var used: Int { snapshot?.used ?? store.transcript.usedTokens }
    private var ratio: Double { size > 0 ? min(1, max(0, Double(used) / Double(size))) : 0 }
    private var categories: [ContextCategory] { snapshot?.categories ?? [] }
    private var summary: String { size > 0 ? "\(ContextUsageSnapshot.compact(used)) / \(ContextUsageSnapshot.compact(size)) (\(Int((ratio * 100).rounded()))%)" : "0" }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if size > 0 {
                Button { expanded.toggle() } label: { header }
                    .buttonStyle(.plain).accessibilityLabel("Context window \(summary)").accessibilityValue(expanded ? "Expanded" : "Collapsed")
            } else {
                // No-data is noninteractive, but retains the original ink color;
                // a disabled AppKit-backed button also dims its whole label.
                header.accessibilityElement(children: .ignore).accessibilityLabel("Context window 0")
            }
            GeometryReader { geometry in
                let total = max(1, size, categories.reduce(0) { $0 + $1.tokens })
                HStack(spacing: 1) {
                    if categories.isEmpty && ratio > 0 { colors[0].frame(width: geometry.size.width * ratio) }
                    else {
                        ForEach(Array(categories.enumerated()), id: \.element.id) { index, row in
                            colors[index % colors.count].frame(width: max(0, geometry.size.width * Double(row.tokens) / Double(total) - 1))
                        }
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 4).background(Theme.text.opacity(0.08)).clipShape(Capsule())
            }.frame(height: 4).padding(.horizontal, 12).padding(.bottom, 10)
            if expanded { categoryList.padding(.horizontal, 12).padding(.bottom, 8) }
            if ratio >= 0.5, store.sessionID != nil {
                HStack(spacing: 8) {
                    Text("压缩较早的对话，释放上下文。").font(Theme.sans(11)).foregroundStyle(Theme.secondary)
                    Spacer(minLength: 4)
                    Button {
                        store.showContextUsage = false
                        Task {
                            do { try await store.compactContext() }
                            catch { store.error = error.localizedDescription }
                        }
                    } label: { Text("Compact session").font(Theme.sans(11)).padding(.horizontal, 7).padding(.vertical, 3) }
                        .buttonStyle(ReferenceButtonStyle(kind: .secondary))
                        .disabled(store.busy || !store.isConnected || stale || fetching)
                        .help(store.busy ? "等待当前任务完成后压缩" : stale ? "发送消息刷新报告后可压缩" : "使用 Pi 压缩当前会话")
                }.padding(.horizontal, 12).padding(.bottom, 8)
            }
            if stale { Text("上次会话报告；发送消息后刷新。").font(Theme.sans(10)).foregroundStyle(Theme.quiet).padding(.horizontal, 12).padding(.bottom, 8) }
            // The original fresh-session branch has only its zero summary + bar.
            if store.sessionID != nil {
                Divider().padding(.horizontal, 12)
                HStack {
                    Button {
                        store.showContextUsage = false; store.openSettings("usage")
                    } label: { Text("See detailed breakdown").font(Theme.sans(12)).padding(.horizontal, 7).padding(.vertical, 3) }.buttonStyle(ReferenceButtonStyle(kind: .secondary))
                    Spacer()
                }.padding(.horizontal, 12).padding(.vertical, 10)
            }
        }.padding(.vertical, 2).foregroundStyle(Theme.text)
    }
    private var header: some View {
        HStack(spacing: 8) {
            Text("Context window").lineLimit(1)
            Spacer(minLength: 4)
            Text(summary).lineLimit(1).monospacedDigit().layoutPriority(1)
            if size > 0 { CDSIcon(symbol: "CaretRight", size: 10).rotationEffect(.degrees(expanded ? 90 : 0)) }
        }.font(Theme.sans(12)).foregroundStyle(Theme.quiet).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8).contentShape(Rectangle())
    }
    private var categoryList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(categories.enumerated()), id: \.element.id) { index, row in
                categoryRow(row.label, tokens: row.tokens, color: colors[index % colors.count], estimated: true)
            }
            if size > 0 { categoryRow("Free space", tokens: max(0, size - (categories.isEmpty ? used : categories.reduce(0) { $0 + $1.tokens })), color: Theme.text.opacity(0.08), estimated: false) }
            if let snapshot, !snapshot.files.isEmpty {
                Divider().padding(.vertical, 4)
                ForEach(Array(snapshot.files.enumerated()), id: \.offset) { _, file in
                    HStack { Text(file["label"].string).lineLimit(1).truncationMode(.middle); Spacer(); Text("~" + ContextUsageSnapshot.compact(file["est_tokens"].integer ?? 0)).foregroundStyle(Theme.quiet) }.font(Theme.sans(12)).frame(height: 18).help(file["path"].string)
                }
            }
            Text(categories.isEmpty ? fetching ? "Loading…" : failure == nil ? "Pi 尚未提供分类数据。" : "暂时无法读取分类数据。" : "分类为运行时估算，当前用量来自会话报告。")
                .font(Theme.sans(10)).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }
    private func categoryRow(_ name: String, tokens: Int, color: Color, estimated: Bool) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(name).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 2)
            Text((estimated ? "~" : "") + ContextUsageSnapshot.compact(tokens)).monospacedDigit().foregroundStyle(Theme.quiet).fixedSize()
            Text(size > 0 ? String(format: "%.1f%%", Double(tokens) / Double(size) * 100) : "—").monospacedDigit().frame(width: 44, alignment: .trailing)
        }.font(Theme.sans(12)).frame(height: 18)
    }
}
