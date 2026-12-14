import SwiftUI

/// Inline task disclosure. It stays in reading order above the result, and the
/// floating panel tracks its measured height even if the user reverses a tap.
struct CuetActivitySteps: View {
    let steps: [PiriActivity]
    var conversationMark: CuetConversationActivityMark? = nil
    var hasReply = false
    @Environment(\.colorScheme) private var scheme
    @CuetReducedMotion private var reduced
    @Environment(\.piriBeginReplyDisclosure) private var beginDisclosure
    @Environment(\.piriReplySoundCue) private var playCue
    @ViewState private var expanded = false
    @ViewState private var hover = false

    private var active: PiriActivity? { steps.last { $0.state == .running } }
    private var failed: Int { steps.filter { $0.state == .failed && $0.evidence != .uncertain }.count }
    private var state: PiriActivity.State { active != nil ? .running : failed > 0 ? .failed : .done }
    private var expandable: Bool { steps.count > 1 || failed > 0 || steps.contains { $0.evidence != nil } }
    private var title: String {
        if let active { return active.liveDescription }
        if failed > 0 {
            return steps.count == 1 ? "\(steps[0].title)未完成" : "\(steps.count) 步中有 \(failed) 步未完成"
        }
        if let review = steps.first(where: { $0.evidence == .uncertain || $0.evidence == .circling })?.evidence {
            return review.rawValue
        }
        let actions = steps.compactMap(\.evidence)
        if let last = actions.last {
            if last.needsReview || actions.count == 1 { return last.rawValue }
            return "已执行 \(actions.count) 项操作"
        }
        return "已完成 \(steps.count) 步"
    }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                beginDisclosure()
                playCue(expanded ? .panelCollapse : .panelExpand, 0.55)
                withAnimation(reduced ? nil : PiriReplyDisclosureRegionMotion.animation) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        if state == .running, let conversationMark {
                            conversationMark(hasReply, reduced)
                                .accessibilityHidden(true)
                                .transition(reduced ? .identity : .opacity)
                        } else {
                            CuetTaskMark(state: state, evidence: failed > 0 ? nil : steps.last(where: { $0.evidence != nil })?.evidence)
                                .transition(reduced ? .identity : .opacity)
                        }
                    }
                    .frame(width: 14, height: 14)
                    .animation(reduced ? nil : CuetMotion.out(duration: 0.22), value: state)
                    Text(title)
                        .foregroundStyle(state == .failed ? palette.danger : state == .running || hover ? palette.ink : palette.inkSecondary)
                        .font(CuetFont.sans(13, weight: .medium))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .animation(reduced ? nil : CuetMotion.out(duration: 0.24), value: title)
                    if expandable {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
                            .foregroundStyle(palette.inkMuted)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                }
                .padding(.horizontal, 8).frame(height: 30)
                .background(hover && !expanded ? palette.hoverFill : .clear, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!expandable)
            .onHover { hover = $0 }
            .accessibilityValue(expanded ? "已展开" : "已收起")

            if expandable {
                PiriReplyDisclosureRegion(expanded: expanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(steps) { step in
                            HStack(alignment: .top, spacing: 9) {
                                CuetTaskMark(state: step.state, evidence: step.evidence).padding(.top, 2)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.state == .running ? step.liveDescription : step.settledLabel)
                                        .font(CuetFont.sans(13)).foregroundStyle(palette.ink)
                                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                                    if let evidence = step.evidence {
                                        Text(evidence.rawValue).font(CuetFont.sans(12)).foregroundStyle(palette.inkSecondary)
                                    } else if step.state == .failed {
                                        Text("未完成").font(CuetFont.sans(12)).foregroundStyle(palette.danger)
                                    }
                                }
                            }.accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(expanded ? 4 : 0)
        .background(expanded ? palette.card : .clear, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// The phone task list uses the same small open ring for pending work and
/// settled states. A tick and an exclamation keep the result legible without color.
struct CuetTaskMark: View {
    let state: PiriActivity.State
    var evidence: CuetActionEvidence.Receipt?
    @Environment(\.colorScheme) private var scheme
    @CuetReducedMotion private var reduced

    var body: some View {
        let palette = CuetPalette.resolve(isDark: scheme == .dark)
        let reviewing = evidence?.needsReview == true
        let color = reviewing ? palette.inkSecondary : state == .failed ? palette.danger : state == .done ? palette.positive : palette.inkSecondary
        ZStack {
            if state == .running {
                CuetSpinner(size: 13, lineWidth: 1.5, tint: color)
            } else {
                Circle().strokeBorder(color, lineWidth: 1.25)
                Image(systemName: reviewing ? "ellipsis" : state == .failed ? "exclamationmark" : "checkmark")
                    .font(.system(size: 8, weight: .bold)).foregroundStyle(color)
                    .transition(reduced ? .identity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: 14, height: 14)
        .animation(reduced ? nil : CuetMotion.out(duration: 0.35), value: state)
        .accessibilityHidden(true)
    }
}
