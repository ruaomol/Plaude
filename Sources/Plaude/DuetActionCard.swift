import SwiftUI

/// The task scheduler owns these events. The channel card only navigates to
/// a real task; hiding the card does not complete the task or answer it.
struct DuetActionCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hidden = Set<String>()
    @ViewState private var opening: String?

    static func next(_ jobs: [PotsJob], profile: String, channel: String, hidden: Set<String>,
                     owns: (String) -> Bool, awaiting: (String) -> Bool) -> PotsJob? {
        let matching = jobs.filter {
            $0.kind == "dot" && $0.target == channel && !$0.session.isEmpty &&
                !hidden.contains(profile + ":" + $0.token) && owns($0.session)
        }
        return matching.first { $0.status == "running" && awaiting($0.session) }
            ?? matching.first { $0.unread }
    }

    private var job: PotsJob? {
        guard store.mode == .duet, store.dotThread?.task == nil, store.previewFile == nil,
              !store.dot.findOpen, !store.hasBlockingDialog, !store.showSearch else { return nil }
        let profile = store.profile
        let channel = store.dotChannel.id
        return Self.next(store.potsJobs, profile: profile, channel: channel, hidden: hidden, owns: { session in
            guard let thread = store.sessionRecords[session]?.dot else { return false }
            return thread.profile == profile && thread.channelID == channel && thread.task != nil
        }, awaiting: { store.navigationActivity($0).awaiting })
    }

    var body: some View {
        let job = job
        Group {
            if let job {
                let token = store.profile + ":" + job.token
                let needsApproval = job.status == "running"
                let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .center, spacing: 9) {
                        CDSIcon(symbol: needsApproval ? "Lightbulb" : "Checklist", size: 17)
                            .frame(width: 34, height: 34)
                            .background(Theme.hover, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(job.title).font(Theme.sans(14, weight: .semibold)).lineLimit(2)
                            Text(label(needsApproval ? "等待你的确认" : job.statusKey))
                                .font(Theme.sans(12)).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        Button {
                            hidden.insert(token)
                        } label: {
                            Text(label("隐藏")).frame(maxWidth: .infinity, minHeight: 33)
                                .background(Capsule().strokeBorder(Theme.border, lineWidth: 0.75))
                        }.buttonStyle(.plain).accessibilityIdentifier("duet.action.hide")
                        Button {
                            guard opening == nil else { return }
                            opening = token
                            Task { @MainActor in
                                defer { if opening == token { opening = nil } }
                                guard store.profile + ":" + job.token == token,
                                      store.mode == .duet, store.dotChannel.id == job.target else { return }
                                await store.revealPots(job)
                            }
                        } label: {
                            ZStack {
                                Text(label("查看任务")).opacity(opening == token ? 0 : 1)
                                if opening == token { ProgressView().controlSize(.small).tint(Theme.canvas) }
                            }.frame(maxWidth: .infinity, minHeight: 33)
                                .foregroundStyle(Theme.canvas).background(Theme.text, in: Capsule())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(label("查看任务")).accessibilityIdentifier("duet.action.open")
                            .disabled(opening != nil || !store.canCreateConversation)
                    }.font(Theme.sans(12, weight: .semibold))
                }
                .foregroundStyle(Theme.text).padding(12)
                .background(Theme.surface, in: shape)
                .overlay { shape.strokeBorder(Theme.border, lineWidth: 0.75).allowsHitTesting(false) }
                .frame(maxWidth: 540)
                .accessibilityElement(children: .contain).accessibilityIdentifier("duet.action.card")
                .transition(transition)
                .id(token)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, job == nil ? 0 : 8)
        .animation(reduced ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.32), value: job?.token)
    }

    private var transition: AnyTransition {
        reduced ? .identity : .opacity.combined(with: .offset(y: 8))
    }

    private func label(_ key: String) -> String {
        InterfaceLanguage.text(key, locale: store.interfaceLocale)
    }
}
