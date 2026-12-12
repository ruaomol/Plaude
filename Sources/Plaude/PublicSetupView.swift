import AppKit
import SwiftUI
import PiKit

/// One first-run decision per public installation, independent of Pi profiles.
/// Until the guide is dismissed the workspace is not mounted behind it: its
/// composer cannot take keyboard focus and there is only one launch target.
struct PublicSetupGate: ViewModifier {
    let isPublic: Bool
    @AppStorage("plaude.public.setup.finished.v1") private var finished = false
    @Environment(\.plaudeReduceMotion) private var reduced

    func body(content: Content) -> some View {
        if isPublic && !finished {
            PublicSetupView {
                withAnimation(reduced ? nil : .easeOut(duration: 0.18)) { finished = true }
            }
        } else {
            content
        }
    }
}

struct PublicSetupView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var saving = false
    let finish: () -> Void

    private func copy(_ zh: String, _ en: String, _ ja: String) -> String {
        switch store.interfaceLocale {
        case "en-US": en
        case "ja-JP": ja
        default: zh
        }
    }

    private var ready: Bool { store.publicChatModelReady }
    private var callReady: Bool { store.publicCallModelReady }
    private var refreshOwner: String? {
        store.isConnected && !store.isStarting && !store.showModelCLI ? store.profile : nil
    }

    private enum Step: Int { case pi = 1, chat, call }
    @ViewState private var step = Step.pi
    private var call: Bool { step == .call }
    private var configured: Bool { call ? callReady : ready }
    @ViewState private var configuring = false

    var body: some View {
        GeometryReader { window in
            let short = window.size.height < 500
            ScrollView {
                VStack(spacing: 0) {
                    progress.launchReveal(.greeting)
                    Spacer(minLength: short ? 16 : 32)
                    hero(short: short)
                        .launchReveal(.details)
                    Spacer(minLength: short ? 22 : 40)
                    VStack(spacing: 6) {
                        if step == .pi { runtimeControls } else { modelControls }
                    }
                    .launchReveal(.composer)
                }
                .frame(maxWidth: 330)
                .padding(.horizontal, 24)
                .padding(.top, short ? 34 : 46)
                .padding(.bottom, short ? 10 : 26)
                .frame(maxWidth: .infinity, minHeight: min(620, window.size.height))
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: min(620, window.size.height))
            .frame(maxHeight: .infinity)
            .background(CallPaper.page)
            .overlay(alignment: .top) { WindowDragArea(preservesResizeEdges: true).frame(height: 32) }
        }
        .foregroundStyle(Theme.text)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("public.setup")
        .onChange(of: ready) { _, connected in
            guard connected, configuring, !call else { return }
            store.showModelCLI = false
            move(.call)
        }
        .onChange(of: store.showModelCLI) { _, shown in
            guard !shown, configuring else { return }
            configuring = false
            if ready && !call { move(.call) }
        }
        .task(id: refreshOwner) {
            guard let owner = refreshOwner else { return }
            await store.refreshCompanionConfiguration()
            guard !Task.isCancelled, refreshOwner == owner else { return }
            await store.refreshCompanionModels()
        }
    }

    private func move(_ destination: Step) {
        configuring = false
        withAnimation(reduced ? nil : .easeInOut(duration: 0.22)) { step = destination }
    }

    private var progress: some View {
        HStack(spacing: 9) {
            HStack(spacing: 4) {
                ForEach(1..<4) { index in
                    Capsule().fill(step.rawValue == index ? Theme.text : Theme.border)
                        .frame(width: step.rawValue == index ? 28 : 12, height: 4)
                }
            }.accessibilityHidden(true)
            Text(verbatim: "\(step.rawValue) / 3")
                .font(Theme.sans(12, weight: .medium)).monospacedDigit().foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 34)
        .overlay(alignment: .trailing) {
            if step == .pi {
                Button { move(.chat) } label: {
                    Text(copy("跳过", "Skip", "スキップ")).font(Theme.sans(13))
                        .foregroundStyle(Theme.secondary).padding(.horizontal, 8).frame(height: 34)
                }
                .buttonStyle(ReferenceButtonStyle(kind: .ghost, radius: 10))
                .disabled(saving)
                .accessibilityIdentifier("public.setup.skip")
            }
        }
        .overlay(alignment: .leading) {
            if step != .pi {
                Button { move(call ? .chat : .pi) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .medium))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(ReferenceButtonStyle(kind: .ghost, radius: 17))
                .disabled(saving)
                .accessibilityLabel(copy("返回", "Back", "戻る"))
                .accessibilityIdentifier("public.setup.back")
            }
        }
    }

    private func hero(short: Bool) -> some View {
        let width: CGFloat = short ? 108 : 150
        return VStack(spacing: short ? 8 : 16) {
            // Keep the same product-page idle frame clock across page changes.
            CallDuetInk(activity: .listening, reduced: reduced)
                .frame(width: width, height: width * 0.72)
            VStack(spacing: 8) {
                Text(title)
                    .font(Theme.serif(short ? 25 : 30))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle).font(Theme.sans(15)).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .id(step)
            .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 8)))
        }
    }

    private var title: String {
        switch step {
        case .pi: copy("欢迎使用 Plaude", "Welcome to Plaude", "Plaude へようこそ")
        case .chat: copy("开始聊天", "Start chatting", "チャットを始める")
        case .call: copy("和小 C 通话", "Talk to Clawd", "小 C と話す")
        }
    }

    private var subtitle: String {
        if step == .pi {
            if !store.publicPiReady && !hasBundle {
                return copy("先安装 Pi，或选择已有版本。", "Install Pi, or choose an existing copy.", "Pi をインストールするか、既存の Pi を選択します。")
            }
            if store.publicPiError != nil && !store.isConnected {
                return copy("无法连接 Pi，请重试或重新选择。", "Couldn’t connect to Pi. Retry or choose another copy.", "Pi に接続できません。もう一度選択してください。")
            }
            if store.publicPiReady && !store.publicPiVersion.isEmpty {
                let version = store.publicPiVersion.replacingOccurrences(of: #"(?i)^pi\s+"#, with: "", options: .regularExpression)
                return copy("Pi \(version) 已就绪", "Pi \(version) is ready", "Pi \(version) の準備ができました")
            }
            return copy("Plaude 通过 Pi 在本机运行。", "Plaude runs on your Mac with Pi.", "Plaude は Mac 上の Pi で動作します。")
        }
        if call {
            return callReady ? copy("通话模型已连接", "Call model connected", "通話モデルを接続しました")
                             : copy("不影响文字聊天，可稍后设置。", "Optional. You can chat without it.", "通話の設定はあとでもできます。")
        }
        return ready ? copy("聊天模型已连接", "Chat model connected", "チャットモデルを接続しました")
                     : copy("连接自己的聊天模型。", "Connect your own model to chat.", "お使いのモデルでチャットしましょう。")
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text).font(Theme.sans(15, weight: .semibold)).foregroundStyle(Theme.canvas)
            .frame(maxWidth: .infinity, minHeight: 46)
    }

    private var hasBundle: Bool {
        FileManager.default.isExecutableFile(atPath: PiRuntime.bundledPublicPi.path)
    }

    private var piAction: String {
        if store.publicPiReady { return copy("使用 Pi", "Use Pi", "Pi を使用") }
        return hasBundle ? copy("使用随附 Pi", "Use bundled Pi", "付属の Pi を使用")
                         : copy("安装指引", "Installation guide", "インストール手順")
    }

    @ViewBuilder private var runtimeControls: some View {
        Button {
            if store.publicPiReady { move(.chat); return }
            guard hasBundle else {
                if let guide = URL(string: "https://docs.pi.dev/latest/quickstart") { NSWorkspace.shared.open(guide) }
                return
            }
            saving = true
            Task { @MainActor in
                defer { saving = false }
                await store.useBundledPublicPi()
                if store.publicPiReady && step == .pi { move(.chat) }
            }
        } label: {
            if saving || store.publicPiChecking {
                ProgressView().controlSize(.small).tint(Theme.canvas)
                    .frame(maxWidth: .infinity, minHeight: 46)
            } else {
                label(piAction)
            }
        }
        .buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 14))
        .disabled(saving || store.publicPiChecking)
        .accessibilityIdentifier("public.setup.pi")
        Button { store.choosePublicPi() } label: {
            Text(copy("选择已有 Pi", "Choose existing Pi", "既存の Pi を選択"))
                .font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 14).frame(height: 36)
        }
        .buttonStyle(ReferenceButtonStyle(kind: .ghost, radius: 12))
        .disabled(saving || store.publicPiChecking || store.busy)
        .accessibilityIdentifier("public.setup.choose")
    }

    @ViewBuilder private var modelControls: some View {
        primary
        if configured {
            Color.clear.frame(height: 36).accessibilityHidden(true)
        } else {
            Button {
                if call { finish() } else { move(.call) }
            } label: {
                Text(call ? copy("稍后设置", "Set up later", "あとで設定")
                          : copy("跳过这一步", "Skip this step", "スキップ"))
                    .font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 14).frame(height: 36)
            }
            .buttonStyle(ReferenceButtonStyle(kind: .ghost, radius: 12))
            .disabled(saving)
            .accessibilityIdentifier("public.setup.skip")
        }
    }

    @ViewBuilder private var primary: some View {
        if saving {
            ProgressView().controlSize(.small).frame(height: 46)
        } else {
            Button {
                if call && callReady { finish() }
                else if !call && ready { move(.call) }
                else { configuring = true; store.modelConfigurationTarget = call ? "call" : "chat"; store.showModelCLI = true }
            } label: {
                label(call ? (callReady ? copy("完成", "Done", "完了") : copy("选择通话模型", "Choose call model", "通話モデルを選択"))
                           : (ready ? copy("下一步", "Continue", "次へ") : copy("连接聊天模型", "Connect chat model", "チャットモデルを接続")))
            }
            .buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 14))
            .accessibilityIdentifier(call ? "public.setup.call" : "public.setup.chat")
        }
    }
}
