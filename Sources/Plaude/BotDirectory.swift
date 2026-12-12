import SwiftUI
import PiKit

/// A single reading column for the directory and its delivery history.
/// Page identity, creations, and running tasks stay owned by AppStore.
struct BotDirectory<People: View>: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Namespace private var tabs
    @ViewBuilder let people: () -> People
    private var activity: Bool { store.page == .botTasks }
    private var hasPeople: Bool { !store.activeCoworkers.isEmpty }
    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = geometry.size.width < 580 ? 20 : 44
            let width = min(840, max(0, geometry.size.width - 2 * inset))
            VStack(spacing: 0) {
                HStack(spacing: 18) {
                    tab("我的团队", active: !activity)
                    tab("协作动态", active: activity)
                    Spacer(minLength: 0)
                    if hasPeople && !activity {
                        Button { store.botEditor = "new" } label: {
                            HStack(spacing: 5) {
                                CDSIcon(symbol: "Add", size: 15)
                                if width > 450 { Text("创建同事").font(Theme.sans(13, weight: .medium)) }
                            }.padding(.horizontal, 11).frame(height: 31)
                        }.buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8))
                            .accessibilityLabel("创建同事")
                            .disabled(store.botWorking || !store.isConnected)
                    }
                }
                .frame(width: width, height: 48)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 0.5) }
                .zIndex(1)
                ScrollView {
                    Group {
                        if activity { BotActivityView() }
                        else if !hasPeople && store.botCreationName == nil && store.botRooms.isEmpty && !store.botCoworkers.contains(where: \.archived) {
                            BotDirectoryWelcome(activity: false)
                        } else { people() }
                    }.frame(width: width, alignment: .topLeading)
                        .frame(minHeight: max(0, geometry.size.height - 49), alignment: .top)
                        .id(activity)
                        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 4)))
                        .frame(maxWidth: .infinity)
                }
                .id(activity)
                .scrollIndicators(.automatic)
            }
            .animation(reduced ? nil : .easeOut(duration: 0.2), value: activity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func tab(_ title: String, active: Bool) -> some View {
        Button {
            guard !active else { return }
            store.playInterfaceCue(.workspaceTab)
            store.page = activity ? .botTeam : .botTasks
        } label: {
            Text(InterfaceLanguage.text(title))
                .font(Theme.sans(15, weight: .medium))
                .foregroundStyle(active ? Theme.text : Theme.secondary)
                .padding(.horizontal, 3).frame(height: 36)
        }
        .buttonStyle(ReferenceButtonStyle(radius: 7))
        .frame(height: 48)
        .overlay(alignment: .bottom) {
            if active { Capsule().fill(Theme.text).frame(height: 2).matchedGeometryEffect(id: "page", in: tabs) }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(title == "我的团队" ? "bot.directory.team" : "bot.directory.activity")
    }
}

struct BotDirectoryWelcome: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hovering = false
    let activity: Bool
    private var canGroup: Bool { store.botGroupCandidates.count >= 2 }
    private var actionTitle: String { activity && canGroup ? "创建群聊" : "创建同事" }
    private var detail: String {
        if activity { return "同事之间的消息和群聊任务会显示在这里。" }
        return "给同事取个名字，告诉它负责什么。"
    }
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 28)
            illustration
                .onHover { hovering = $0 }
                .accessibilityHidden(true)
                .padding(.bottom, 14)
            Text(activity ? "还没有协作记录" : "从一位同事开始")
                .font(Theme.serif(26)).tracking(-0.45).foregroundStyle(Theme.text)
            Text(InterfaceLanguage.text(detail))
                .font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                .lineSpacing(4).frame(maxWidth: 372).padding(.top, 9)
            HStack(spacing: 10) {
                Button { store.botEditor = activity && canGroup ? "group" : "new" } label: {
                    HStack(spacing: 6) {
                        CDSIcon(symbol: "Add", size: 15)
                        Text(InterfaceLanguage.text(actionTitle))
                    }.foregroundStyle(Theme.canvas).padding(.horizontal, 15).frame(height: 36)
                }.buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 9))
                    .accessibilityIdentifier("bot.directory.create")
                if !activity {
                    Button { Task { await store.beginBotTeam() } } label: {
                        HStack(spacing: 6) {
                            if store.botWorking { SparkLoadingView(size: 15, delay: 0, variant: .inline) }
                            Text("和 Plaude 组建团队")
                        }.padding(.horizontal, 13).frame(height: 36)
                    }.buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 9))
                }
            }
            .font(Theme.sans(13, weight: .medium))
            .disabled(store.botWorking || !store.isConnected)
            .padding(.top, 24)
            Spacer(minLength: 32)
            Color.clear.frame(height: 46)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 6)
    }

    private var illustration: some View {
        let open = hovering && !reduced
        return ZStack(alignment: .bottom) {
            if activity {
                // This is decorative hand-drawn artwork, never a roster entry.
                Path { path in
                    path.move(to: CGPoint(x: 58, y: 41))
                    path.addQuadCurve(to: CGPoint(x: 155, y: 40), control: CGPoint(x: 101, y: -13))
                }.stroke(Theme.secondary.opacity(0.46), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [2, 5]))
                OfficialSpark(size: 19).padding(5).background(Theme.canvas, in: Circle())
                    .position(x: 105, y: open ? 10 : 16)
                figure("headphones", size: 91).offset(x: open ? -58 : -51)
                figure("flower", size: 86).offset(x: open ? 58 : 51)
            } else {
                figure("beanie", size: 78).offset(x: open ? -79 : -70, y: -1)
                figure("flower", size: 76).offset(x: open ? 79 : 70, y: -1)
                figure("none", size: 108).offset(y: open ? 0 : 3)
            }
        }.frame(width: 210, height: 111)
            .animation(reduced ? nil : BotMotion.layout, value: open)
            .contentShape(Rectangle())
    }
    private func figure(_ shape: String, size: CGFloat) -> some View {
        BotAvatarView(shape: shape, hovered: hovering, framing: "stage")
            .frame(width: size, height: size * 0.94)
            .allowsHitTesting(false)
    }
}
