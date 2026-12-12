import AppKit
import SwiftUI
import PiKit
@testable import Plaude

private struct SubagentsProbeStage: View {
    let subagents: [CodexSubagent]
    let dark: Bool
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            // Replicate the exact Code header icon cluster to verify visual harmony.
            HStack(spacing: 4) {
                HStack(spacing: 6) {
                    CodeProviderMark(kind: .codex, size: 13)
                    Text("排查 Plaude 接入 Codex…")
                        .font(Theme.sans(12.5, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    CDSIcon(symbol: "X", size: 11).foregroundStyle(Theme.quiet)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Theme.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Button {} label: { CDSIcon(symbol: "Add", size: 16).frame(width: 26, height: 28) }
                    .buttonStyle(SidebarButtonStyle())
                Spacer()
                toolbarIcon("ListCard", selected: false, neutral: true)
                Rectangle().fill(Theme.border).frame(width: 1, height: 18).padding(.horizontal, 2)
                toolbarIcon("AgentsSimple", selected: true)
                toolbarIcon("CommandLinePrompt", selected: false)
                toolbarIcon("FileDiff", selected: false)
                toolbarIcon("Play", selected: false)
                toolbarIcon("Folder", selected: false)
                CDSIcon(symbol: "DotsVertical", size: 18).foregroundStyle(Theme.secondary).frame(width: 24, height: 28)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Theme.canvas)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border.opacity(0.45)).frame(height: 0.5) }

            ZStack(alignment: .topTrailing) {
                Theme.canvas
                CodeSubagentsPanel(subagents: subagents)
                    .modifier(CodePaneCard(floating: true, surface: Theme.surface))
                    .frame(width: 380, height: 420)
                    .padding(.top, 10)
                    .padding(.trailing, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 620, height: 500)
        .background(Theme.canvas)
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func toolbarIcon(_ symbol: String, selected: Bool, neutral: Bool = false) -> some View {
        Button {} label: {
            CDSIcon(symbol: symbol, size: 18).frame(width: 26, height: 28)
        }
        .buttonStyle(ReferenceButtonStyle(selected: selected && !neutral, expanded: selected && neutral, radius: 7))
        .foregroundStyle(selected && !neutral ? Theme.adaptive(0x275681, 0x7AA7D9) : Theme.secondary)
    }
}

@main struct CodeSubagentsPanelProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw RPCError(message) }
        }

        // 1. Presentation unit assertions
        let sample = [
            CodexSubagent(id: "11111111-1111-1111-1111-111111111101", title: "/root/local_arch", role: "explorer", status: "completed", model: "gpt-5.4", text: "Mapped local workspace architecture and ACP entrypoints."),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111102", title: "/root/t3code_compare", role: "", status: "interrupted", model: "", text: ""),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111103", title: "/root/runtime_checks", role: "", status: "interrupted", model: "", text: ""),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111104", title: "/root/codex_transport_fix", role: "worker", status: "completed", model: "gpt-5.4", text: "Verified stdio frame framing."),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111105", title: "/root/code_integrations", role: "explorer", status: "running", model: "gpt-5.4", text: "Inspecting Code workspace provider routing…"),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111106", title: "/root/bot_integrations", role: "explorer", status: "running", model: "gpt-5.4", text: "Auditing Bot Codex profiles and handoffs…"),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111107", title: "/root/inspect_openbot", role: "researcher", status: "running", model: "gpt-5.4", text: "Checking CopilotKit/openbot ACP client…"),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111108", title: "/root/design_antigravity_acp", role: "architect", status: "running", model: "gpt-5.4", text: "Designing long-lived agy process pool and idle eviction…"),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111109", title: "/root/audit_codex_path", role: "", status: "completed", model: "", text: ""),
            CodexSubagent(id: "11111111-1111-1111-1111-111111111110", title: "/root/align_wrapper_protocol", role: "", status: "errored", model: "", text: "Connection closed before final receipt.")
        ]

        try require(CodexSubagentPresentation.displayTitle(for: sample[7], locale: "zh-CN") == "Design antigravity acp", "Path title was not humanized")
        try require(CodexSubagentPresentation.rawPath(for: sample[7]) == "/root/design_antigravity_acp", "Raw path should be preserved")
        try require(CodexSubagentPresentation.displayTitle(for: CodexSubagent(id: "abcdef12-0000-0000-0000-000000000000", title: "Antigravity Designer"), locale: "zh-CN") == "Antigravity Designer", "Named subagent must keep its exact title")
        try require(CodexSubagentPresentation.displayTitle(for: CodexSubagent(id: "abcdef12-0000-0000-0000-000000000000"), locale: "en-US") == "Subagents abcdef", "Fallback title should localize")

        let partitioned = CodexSubagentPresentation.partition(sample)
        try require(partitioned.active.count == 4, "Expected 4 active subagents")
        try require(partitioned.finished.count == 6, "Expected 6 finished subagents")
        try require(partitioned.active.first?.id == sample[7].id, "Most recent active subagent should appear first")
        try require(partitioned.finished.first?.id == sample[9].id, "Most recent finished subagent should appear first")

        try require(CodexSubagentPresentation.statusLabel(for: "running", locale: "zh-CN") == "处理中", "zh-CN running label mismatch")
        try require(CodexSubagentPresentation.statusLabel(for: "completed", locale: "en-US") == "Completed", "en-US completed label mismatch")
        try require(CodexSubagentPresentation.statusLabel(for: "interrupted", locale: "ja-JP") == "中断", "ja-JP interrupted label mismatch")
        try require(CodexSubagentPresentation.statusIcon(for: .completed) == "CheckCircle", "Completed should use official CheckCircle glyph")
        try require(CodexSubagentPresentation.statusIcon(for: .interrupted) == "StopCircle", "Interrupted should use official StopCircle glyph")
        try require(CodexSubagentPresentation.statusIcon(for: .errored) == "WarningCircle", "Errored should use official WarningCircle glyph")
        try require(CodexSubagentPresentation.buttonTooltip(subagents: sample, locale: "zh-CN") == "子代理（4 进行中 · 共 10）", "zh-CN tooltip mismatch")
        try require(CodexSubagentPresentation.buttonTooltip(subagents: sample, locale: "en-US") == "Subagents (4 running · 10 total)", "en-US tooltip mismatch")
        try require(CodexSubagentPresentation.headerSummary(subagents: sample, locale: "zh-CN") == "4 进行中 · 10", "Header summary mismatch")

        // 2. Render both light and dark visual verification snapshots if --snapshot-dir is passed.
        if let flag = CommandLine.arguments.firstIndex(of: "--snapshot-dir"), flag + 1 < CommandLine.arguments.count {
            let outDir = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

            let suite = "plaude.subagents-probe." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defaults.set(true, forKey: "independentRuntimeV1")
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }

            let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: temp.appendingPathComponent("index.json"))
            let prefs = InterfacePreferences(defaults: defaults)
            prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false
            store.workspace = temp.path
            store.mode = .code
            store.codeProvider = .codex
            store.showCodeSubagents = true
            defer { store.shutdown() }

            for (name, dark) in [("subagents-light.png", false), ("subagents-dark.png", true)] {
                let root = SubagentsProbeStage(subagents: sample, dark: dark)
                    .environmentObject(store)
                    .environmentObject(prefs)
                    .environment(\.plaudeReduceMotion, true)
                let host = NSHostingView(rootView: root)
                host.frame = NSRect(x: 0, y: 0, width: 620, height: 500)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = host.appearance
                window.contentView = host
                window.orderOut(nil)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(120))
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    throw RPCError("Failed to capture bitmap rep")
                }
                host.cacheDisplay(in: host.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else {
                    throw RPCError("Failed to encode PNG")
                }
                try png.write(to: outDir.appendingPathComponent(name))
                window.orderOut(nil)
            }
        }

        print("PASS: CodexSubagentPresentation & CodeSubagentsPanel native checks")
    }
}
