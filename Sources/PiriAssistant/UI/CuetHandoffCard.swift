import SwiftUI

/// Fold the original receipt and later scheduler updates into a single card.
struct CuetHandoffCard: View {
    let handoff: PiriReplyCard.Handoff
    @Environment(\.cuetHandoffStore) private var store

    var body: some View {
        if let store {
            LiveHandoff(store: store, receipt: handoff)
        } else {
            HandoffBody(receipt: handoff)
        }
    }
}

private struct LiveHandoff: View {
    @ObservedObject var store: CuetHandoffStore
    let receipt: PiriReplyCard.Handoff

    var body: some View {
        let current = store.liveRecord(for: receipt).map(PiriReplyCard.Handoff.init(record:)) ?? receipt
        HandoffBody(receipt: current, artifacts: store.artifacts(for: current)) { file, preview in
            store.accessArtifact(file, preview: preview, receipt: current)
        }
    }
}

private struct HandoffStatus: View {
    let status: CuetHandoffRecord.Status

    var body: some View {
        switch status {
        case .running: CuetTaskMark(state: .running)
        case .completed: CuetTaskMark(state: .done)
        case .failed: CuetTaskMark(state: .failed)
        case .cancelled, .handedOff, .review:
            Image(systemName: status == .review ? "clock" : status == .cancelled ? "minus.circle" : "arrow.up.right.circle")
                .font(.system(size: 14)).frame(width: 14, height: 14).accessibilityHidden(true)
        }
    }
}

private struct HandoffBody: View {
    let receipt: PiriReplyCard.Handoff
    @Environment(\.colorScheme) private var scheme
    @Environment(\.cuetOpenHandoff) private var open
    @Environment(\.cuetStopHandoffTask) private var stop
    @Environment(\.piriReplySoundCue) private var cue
    @CuetReducedMotion private var reduced
    @ViewState private var openFailed = false
    var artifacts: [CuetJobArtifact] = []
    var access: (CuetJobArtifact, Bool) -> CuetJobArtifactAccess = { _, _ in .unavailable }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: scheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                HandoffStatus(status: receipt.status)
                Text(receipt.kind.badge + " · " + receipt.status.label)
                    .font(CuetFont.sans(12.5, weight: .medium))
                    .contentTransition(.opacity)
            }
            .foregroundStyle(receipt.status == .failed ? palette.danger : palette.inkSecondary)
            Text(receipt.title).font(CuetFont.sans(15, weight: .semibold))
                .foregroundStyle(palette.ink).lineLimit(3).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if let result = receipt.resultSummary, !result.isEmpty, result != receipt.title {
                Text(result).font(CuetFont.sans(14)).foregroundStyle(palette.inkSecondary)
                    .lineLimit(3).lineSpacing(2).plaudeSelectableText()
            }
            CuetArtifactList(artifacts: artifacts, access: access)
            if openFailed {
                Text("暂时无法打开，请稍后再试。").font(CuetFont.sans(12)).foregroundStyle(palette.danger)
            }
            HStack(spacing: 8) {
                if receipt.kind == .backgroundTask, receipt.status.isActive, let id = receipt.taskID {
                    CuetDuetActionPill(title: "停止", primary: false, phase: .idle, height: 34) {
                        stop(id)
                    }
                }
                CuetDuetActionPill(title: receipt.kind.actionTitle, primary: true, phase: .idle, height: 34) {
                    openFailed = !open(receipt)
                    cue(openFailed ? .failure : .messageTap, 0.75)
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
        .animation(reduced ? nil : CuetMotion.out(duration: 0.28), value: receipt.status)
    }
}

/// One disclosure per channel. Background work remains reachable even after
/// the floating reply has closed, without a second counter on every reply.
struct CuetWorkspaceHandoffShelf: View {
    @ObservedObject var store: CuetHandoffStore
    let channelID: String
    let onOpen: (CuetHandoffRecord) -> Void
    let onStop: (String) -> Void
    @ViewState private var expanded = false
    @CuetReducedMotion private var reduced
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tasks = store.records(forChannel: channelID).filter { $0.kind.opensTaskPanel }
        let palette = CuetPalette.resolve(isDark: scheme == .dark)
        if let first = tasks.first {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(reduced ? nil : CuetMotion.out(duration: 0.3)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 7) {
                        HandoffStatus(status: tasks.first(where: { $0.status.isActive })?.status ?? first.status)
                        Text("任务交接").font(CuetFont.sans(13, weight: .medium))
                        Text("\(tasks.count)").monospacedDigit()
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .foregroundStyle(palette.inkSecondary).padding(.vertical, 5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(tasks) { item in
                                HStack(spacing: 10) {
                                    Button { onOpen(item) } label: {
                                        HStack(spacing: 9) {
                                            HandoffStatus(status: item.status)
                                            Text(item.title).lineLimit(1).foregroundStyle(palette.ink)
                                            Spacer(minLength: 4)
                                            Text(item.status.label).foregroundStyle(palette.inkMuted)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    if item.kind == .backgroundTask, item.status.isActive, let id = item.taskID {
                                        Button("停止") { onStop(id) }.foregroundStyle(palette.danger)
                                    }
                                }
                                .font(CuetFont.sans(13)).buttonStyle(.plain).padding(.vertical, 9)
                            }
                        }
                    }
                    .frame(maxHeight: 156).fixedSize(horizontal: false, vertical: true)
                    .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 5)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: channelID) { _, _ in expanded = false }
        }
    }
}
