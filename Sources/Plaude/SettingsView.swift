import SwiftUI
import AppKit
import PiKit
import PiriAssistant

private enum SettingsPage: String, CaseIterable, Identifiable {
    case general, usage, code, system, clawd, cuet, skills, connectors
    var id: String { rawValue }
    var title: String {
        switch self { case .general: "常规"; case .usage: "用量"; case .code: "Code"; case .system: "系统"; case .clawd: "桌宠"; case .cuet: "Cuet"; case .skills: "Skills"; case .connectors: "连接器" }
    }
    var icon: String {
        switch self { case .general: "Settings"; case .usage: "Chart"; case .code: "Code"; case .system: "Computer"; case .clawd: "Smiley"; case .cuet: "Voice"; case .skills: "Scroll"; case .connectors: "Connectors" }
    }
    var searchText: String {
        let terms: String = switch self {
        case .general: "外观 主题 字体 文字大小 动效 界面音效 音量"
        case .clawd: "Clawd 桌宠 螃蟹 桌面 陪伴 位置 大小 快捷对话 快捷键 通话 语音 主动搭话 模型 工作区 权限 观察 历史 唤醒"
        case .cuet: "助手 唤醒词 麦克风 语音 音乐 划词 圈选 转写 动效 记忆 模型 权限 Mac Duet Apple Music"
        case .usage: "Usage tokens 用量 输入 输出 每日 统计"
        case .code: "工作文件夹 模型 provider Pi 权限"
        case .system: "版本 存储 本地 数据 连接 Pi 通知 提醒 通知中心"
        case .skills: "技能 SKILL.md"
        case .connectors: "MCP 服务 配置"
        }
        return title + " " + terms
    }
}

/// Window-inset settings dialog measured against Claude Desktop 2.42304.0.
struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeContentWidth) private var contentWidth
    @EnvironmentObject private var preferences: InterfacePreferences
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @ViewState private var page = SettingsPage.general
    @ViewState private var query = ""
    private var pages: [SettingsPage] {
        SettingsPage.allCases.filter { query.isEmpty || $0.searchText.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        HStack(spacing: 0) {
            navigation.frame(width: 212)
            Rectangle().fill(Theme.border).frame(width: 0.5)
            ZStack(alignment: .topLeading) {
                pageContent(page).id(page)
                    .transition(AppMotion.detail(reduced: reduceMotion))
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(reduceMotion ? nil : AppMotion.layout, value: page)
        }.background(Theme.canvas).foregroundStyle(Theme.text)
        .overlay(alignment: .topTrailing) {
            IconButton(icon:"X",label:ui("关闭设置")) { store.showSettings = false }.padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border.opacity(0.8), lineWidth: 0.5))
        .shadow(color: Color(red: 0.16, green: 0.14, blue: 0.12).opacity(0.16), radius: 28, y: 12)
        .onExitCommand { store.showSettings = false }
        .task(id: store.settingsPresentationRevision) {
            page = SettingsPage(rawValue: store.settingsDestination) ?? .general
            query = ""
        }
        .accessibilityElement(children: .contain).accessibilityLabel("设置")
    }
    private func pageContent(_ destination: SettingsPage) -> some View {
        Group {
            switch destination {
            case .clawd: clawd
            case .cuet:
                if let assistant = store.assistant {
                    CuetSettingsView(assistant: assistant).id(store.profile)
                }
            default:
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        switch destination {
                        case .general: general
                        case .usage: UsageSettingsView()
                        case .code: code
                        case .system: system
                        case .skills: skillSettings
                        case .connectors: connectorSettings
                        case .clawd, .cuet: EmptyView()
                        }
                    }.padding(.horizontal, 24).padding(.top, 60).padding(.bottom, 32)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .modifier(SelectionPageInteraction(selection: $page, destination: destination))
        .accessibilityIdentifier("settings.page." + destination.rawValue)
    }
    private var navigation: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CDSIcon(symbol: "Search", size: 20).foregroundStyle(Theme.quiet)
                TextField(ui("搜索"),text:$query).textFieldStyle(.plain).font(Theme.sans(14)).accessibilityLabel(ui("搜索设置"))
                if !query.isEmpty {
                    Button { query = "" } label: { CDSIcon(symbol: "X", size: 14) }.buttonStyle(MotionButtonStyle()).accessibilityLabel("清除搜索")
                }
            }.padding(.horizontal, 10).frame(height: 32)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.7)).padding(12)
            SidebarWebSurface(role: "settingsNavigation", filter: query)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(maxHeight: .infinity).background(Theme.sidebar)
    }
    private var general: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("外观")
            row("主题") {
                SettingsSegments(selection: $preferences.appearance, options: [.init(value: "system", title: "系统", icon: "Computer"), .init(value: "light", title: "浅色", icon: "Sun"), .init(value: "dark", title: "深色", icon: "Moon")])
            }
            row("对话字体") {
                Menu {
                    fontOption("Anthropic Serif", value: "serif")
                    fontOption("Anthropic Sans", value: "sans")
                    fontOption("系统字体", value: "system")
                    fontOption("等宽字体", value: "mono")
                } label: {
                    HStack(spacing: 9) {
                        Text(fontName).font(Theme.conversation(14, family: preferences.conversationFont))
                        CDSIcon(symbol: "CaretDown", size: 14).foregroundStyle(Theme.quiet)
                    }.padding(.horizontal, 10).frame(height: 32)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("对话字体：\(fontName)")
            }
            row("对话文字大小",detail:"调整对话正文的显示大小。") {
                SettingsSegments(selection: $preferences.textSize, options: [.init(value: "small", title: "小号"), .init(value: "medium", title: "中等"), .init(value: "large", title: "大号")])
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(ui("文字有温度，灵感会发光。"))
                    .font(Theme.conversation(preferences.bodySize, family: preferences.conversationFont)).lineSpacing(5)
                Text(ui("字体与字号预览")).font(Theme.sans(10)).foregroundStyle(Theme.quiet)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border.opacity(0.8), lineWidth: 0.5))
                .padding(.bottom, 8)
                .accessibilityElement(children: .combine).accessibilityLabel("字体与字号预览：\(fontName)")
            row("动效",detail:InterfaceMotion.detail(mode:preferences.motion,system:systemReduceMotion),separator:false) {
                VStack(alignment:.trailing,spacing:10) {
                    SettingsSegments(selection:$preferences.motion,options:[.init(value:"system",title:"跟随系统"),.init(value:"reduced",title:"减弱动效")])
                    HStack(spacing:7) {
                        ClaudeActivity(phase:.waiting,size:18).frame(width:20,height:20).accessibilityHidden(true)
                        Text(ui(InterfaceMotion.status(mode:preferences.motion,system:systemReduceMotion))).font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                    }
                }
            }
            heading("声音", top: 24)
            row("界面音效", detail: "启动、发送、完成和操作反馈", separator: preferences.interfaceSounds) {
                ClawdSettingsToggle("界面音效", value: $preferences.interfaceSounds)
            }
            if preferences.interfaceSounds {
                row("音量", separator: false) {
                    HStack(spacing: 10) {
                        ClawdSettingsSlider("音量", value: $preferences.interfaceVolume, range: 0...1,
                            display: "\(Int((preferences.interfaceVolume * 100).rounded()))%", width: 116)
                        Button { store.playInterfaceCue(.launch) } label: {
                            CDSIcon(symbol: "Speaker", size: 16).frame(width: 28, height: 28)
                        }.buttonStyle(ReferenceButtonStyle()).accessibilityLabel(ui("试听")).help(ui("试听"))
                    }
                }
            }
        }
    }
    private var clawd: some View {
        ClawdSettingsView()
    }
    private var fontName: String {
        switch preferences.conversationFont { case "sans": "Anthropic Sans"; case "system": ui("系统字体"); case "mono": ui("等宽字体"); default: "Anthropic Serif" }
    }
    private func fontOption(_ name: String, value: String) -> some View {
        Button { preferences.conversationFont = value } label: {
            if preferences.conversationFont == value { Label(ui(name), systemImage: "checkmark") } else { Text(ui(name)) }
        }
    }
    private var code: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Code")
            row("工作文件夹", detail: store.workspace) { settingsButton("更改…") { store.chooseWorkspace() }.disabled(store.busy) }
            row("模型", detail: store.activeWorkspaceModelLabel.isEmpty ? "选择提供商，然后连接你要使用的模型。" : store.activeWorkspaceModelLabel) {
                settingsButton("配置模型…") {
                    store.showSettings = false
                    store.modelConfigurationTarget = "chat"
                    store.showModelCLI = true
                }
            }
            row("工具权限",detail:"选择 Pi 执行命令和修改文件前的确认方式。",separator:false) {
                ApprovalPickerButton(fontSize: 14)
            }
        }
    }
    private var system: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("系统")
            row("版本") {
                Text(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.1.0").font(Theme.sans(14))
                    .help(Bundle.main.object(forInfoDictionaryKey:"PlaudeBuildRevision") as? String ?? "")
            }
            row("Pi 连接") {
                HStack(spacing:14) {
                    Text(ui(store.isConnecting ? "连接中…":store.isConnected ? "已连接":"未连接")).font(Theme.sans(13)).foregroundStyle(Theme.quiet)
                    settingsButton("重新连接") { Task { await store.connect() } }.disabled(store.busy || store.isConnecting)
                }
            }
            if PlaudeEdition.isPublic {
                let hasBundledPi = FileManager.default.isExecutableFile(atPath: PiRuntime.bundledPublicPi.path)
                row("Pi 运行环境", detail: store.publicPiVersion.isEmpty ? store.executable : store.publicPiVersion) {
                    HStack(spacing: 8) {
                        if hasBundledPi && PiRuntime.selectedPublicPi != nil {
                            settingsButton("使用随附 Pi") {
                                Task { await store.useBundledPublicPi() }
                            }.disabled(store.busy || store.publicPiChecking)
                        }
                        settingsButton("选择已有 Pi") { store.choosePublicPi() }
                            .disabled(store.busy || store.publicPiChecking)
                    }
                }
                row("模型配置", detail: store.activeWorkspaceModelLabel.isEmpty ? "尚未选择聊天模型" : store.activeWorkspaceModelLabel) {
                    settingsButton("配置模型…") {
                        store.showSettings = false
                        store.modelConfigurationTarget = "chat"
                        store.showModelCLI = true
                    }
                }
                row("首次使用引导", detail: "重新配置运行环境、聊天模型与 Cuet 助手。") {
                    settingsButton("重新打开") {
                        store.showSettings = false
                        store.showPublicSetupGuide = true
                    }
                }
            }
            row("本地数据") { settingsButton("打开文件夹") { NSWorkspace.shared.open(PiRuntime.root.deletingLastPathComponent()) } }
            row("后台任务通知", separator: false) {
                PlaudeNativeNotificationPreferences()
            }
            .help(ui("Plaude 不在前台时，提醒任务完成、失败或需要确认。"))
        }
    }
    private var skillSettings: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Skills")
            row("技能库",detail:"管理已添加的 Skills，或发现适合您的新技能。", separator: false) {
                settingsButton("管理 Skills") { openCustomization("Skills") }
            }
        }
    }
    private var connectorSettings: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("连接器")
            row("MCP 服务",detail:"连接外部工具与数据，查看授权和连接状态。") {
                settingsButton("管理连接器") { openCustomization("连接器") }
            }
        }
    }
    private func openCustomization(_ destination: String) {
        store.customizationDestination = destination
        store.page = .customize
        store.showSettings = false
    }
    private func heading(_ title: String, top: CGFloat = 0) -> some View {
        Text(ui(title)).font(Theme.sans(16, weight: .semibold)).padding(.top, top).padding(.bottom, 20)
    }
    private func row<Control: View>(_ title: String, detail: String? = nil, separator: Bool = true, @ViewBuilder control: () -> Control) -> some View {
        VStack(spacing: 0) {
            let layout = contentWidth < 700 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 24))
            layout {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ui(title)).font(Theme.sans(14))
                    if let detail, !detail.isEmpty {
                        Text(ui(detail)).font(Theme.sans(14)).foregroundStyle(Theme.quiet).lineSpacing(4).plaudeSelectableText().fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                control().layoutPriority(1)
            }.padding(.vertical, 16).frame(minHeight: 56)
            if separator { Rectangle().fill(Theme.border.opacity(0.7)).frame(height: 0.5) }
        }
    }
    private func emptyState(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.sans(14, weight: .medium))
            Text(detail).font(Theme.sans(13)).foregroundStyle(Theme.quiet).lineSpacing(4)
        }.padding(.vertical, 28)
    }
    private func settingsButton(_ title: String, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(ui(title)).font(Theme.sans(14)).lineLimit(1)
                if let icon { CDSIcon(symbol: icon, size: 14).foregroundStyle(Theme.quiet) }
            }.padding(.horizontal, 10).frame(height: 30)
        }.buttonStyle(SettingsControlStyle())
    }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key,locale:store.interfaceLocale) }
}
private struct SettingsControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ReferenceButtonStyle(kind:.secondary,radius:8).makeBody(configuration:configuration)
    }
}
struct SettingsSegments: View {
    struct Option { let value: String; let title: String; var icon: String? = nil }
    @Binding var selection: String
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Namespace private var segmentSelection
    let options: [Option]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                Button { selection = option.value } label: {
                    Group {
                        if let icon = option.icon { CDSIcon(symbol: icon, size: 20).frame(width: 28) }
                        else { Text(InterfaceLanguage.text(option.title,locale:locale.identifier)).font(Theme.sans(14)).padding(.horizontal, 10) }
                    }.frame(height: 28)
                        .background {
                            if selection == option.value { RoundedRectangle(cornerRadius: 7).fill(Theme.surface).matchedGeometryEffect(id: "selected", in: segmentSelection) }
                        }
                        .shadow(color: .black.opacity(selection == option.value ? 0.12 : 0), radius: 1)
                }.buttonStyle(MotionButtonStyle()).foregroundStyle(selection == option.value ? Theme.text : Theme.secondary)
                    .accessibilityLabel(InterfaceLanguage.text(option.title,locale:locale.identifier)).accessibilityAddTraits(selection == option.value ? .isSelected : []).help(InterfaceLanguage.text(option.title,locale:locale.identifier))
            }
        }.animation(reduceMotion ? nil : AppMotion.panel, value: selection).padding(2).background(Theme.hover.opacity(0.85), in: RoundedRectangle(cornerRadius: 8)).fixedSize()
    }
}

