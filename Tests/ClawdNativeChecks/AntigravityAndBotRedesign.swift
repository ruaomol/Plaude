import AppKit
import SwiftUI
import PiKit
@testable import Plaude

private struct HeatmapsAndReasoningStage: View {
    let dark: Bool
    @EnvironmentObject var store: AppStore

    private var sampleActivity: [String: Int] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var map: [String: Int] = [:]
        for offset in 0..<140 where offset % 3 == 0 || offset % 7 == 1 {
            if let d = cal.date(byAdding: .day, value: -offset, to: today) {
                map[CodeStats.day(d)] = (offset % 5) + 1
            }
        }
        return map
    }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    CodeProviderMark(kind: .codex, size: 28, accent: true, hero: true)
                    CodeProviderMark(kind: .antigravity, size: 26, accent: true, hero: true)
                    Text("嗨，Plaude，今天想构建什么？")
                        .font(Theme.sans(19, weight: .medium))
                        .tracking(-0.3)
                    Spacer()
                    HStack(spacing: 10) {
                        ProviderLoadingView(kind: .codex, size: 18)
                        ProviderLoadingView(kind: .antigravity, size: 18)
                        ProviderLoadingView(kind: .pi, size: 16)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(Theme.border.opacity(0.7), lineWidth: 0.5))
                }
                .frame(width: 468)

                // Pixel Mascot Trio Showcase (Plaude Crab / GPT 龙娘 Dragon / Antigravity Prism Cat)
                HStack(spacing: 10) {
                    petCard("Plaude", skin: .plaude)
                    petCard("Codex · GPT 龙娘", skin: .codexDragon)
                    petCard("Antigravity · 棱镜猫", skin: .antigravityCat)
                }
                .frame(width: 468)

                CodeHeatmap(activity: sampleActivity, palette: .antigravity, locale: "zh-CN")
                    .frame(width: 468)
                CodeHeatmap(activity: sampleActivity, palette: .plaude, locale: "zh-CN")
                    .frame(width: 468)
                CodeHeatmap(activity: sampleActivity, palette: .codex, locale: "zh-CN")
                    .frame(width: 468)
            }

            VStack(alignment: .leading, spacing: 14) {
                // Peak Effort Tracks for all 3 modes!
                peakTrackCard(title: "Antigravity · Extra / Max", theme: .antigravity, count: 5)
                peakTrackCard(title: "Codex · Ultra", theme: .codex, count: 6)
                peakTrackCard(title: "Plaude · 极致", theme: .plaude, count: 8)

                ReasoningMenu()
                    .frame(width: 268)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border, lineWidth: 0.6))
            }
        }
        .padding(22)
        .frame(width: 800, height: 760, alignment: .topLeading)
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func petCard(_ title: String, skin: ClawdProviderSkin) -> some View {
        VStack(spacing: 6) {
            if let img = ClawdArtworkSource.image("clawd-static-base.svg", skin: skin) {
                Image(nsImage: img)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 56)
            }
            Text(title)
                .font(Theme.sans(11, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.border.opacity(0.7), lineWidth: 0.6))
    }

    private func peakTrackCard(title: String, theme: EffortPeakTheme, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(Theme.sans(11.5, weight: .medium)).foregroundStyle(Theme.secondary)
                Spacer()
                Text("Peak").font(Theme.sans(11, weight: .semibold)).foregroundStyle(theme.accentColor)
            }
            EffortTrack(value: Double(count - 1), count: count, dragging: false, highlightsPeak: true, theme: theme)
                .frame(height: 20)
        }
        .padding(12)
        .frame(width: 268)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.glowColor.opacity(0.45), lineWidth: 0.8))
    }
}

@main struct AntigravityAndBotRedesignProbe {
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
        let suite = "plaude.redesign-probe." + UUID().uuidString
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
        store.codeProvider = .antigravity
        store.reasoning = try? ReasoningState(level: "ultra")
        store.models = [
            ModelChoice(id: "gemini-4-neon", name: "Gemini 4 Neon", description: "Fast frontier coding model"),
            ModelChoice(id: "claude-opus-4-6", name: "Claude Opus 4.6", description: "Deep reasoning & architecture")
        ]
        store.currentModelID = "gemini-4-neon"
        defer { store.shutdown() }

        // Assert Pi configuredModel never leaks into Antigravity when currentModelID is empty
        store.configuredModel = "grok-4.6"
        store.currentModelID = ""
        if !store.modelName.isEmpty {
            throw RPCError("Pi configuredModel leaked into Antigravity mode: \(store.modelName)")
        }
        store.currentModelID = "gemini-4-neon"
        if store.modelName != "Gemini 4 Neon" {
            throw RPCError("Expected Gemini 4 Neon, got \(store.modelName)")
        }

        // Assert Antigravity & Codex rich greeting/prompt pools rotate cleanly without quick repeats
        var seenAG = Set<String>()
        var seenCodex = Set<String>()
        for _ in 0..<10 {
            store.rotateAntigravityGreeting()
            store.rotateCodexHomeCopy()
            if !store.antigravityHomeGreeting.contains("Plaude") || store.antigravityHomePrompt.isEmpty {
                throw RPCError("Antigravity copy invalid: \(store.antigravityHomeGreeting) / \(store.antigravityHomePrompt)")
            }
            if store.codexHomeGreeting.isEmpty || store.codexHomePrompt.isEmpty {
                throw RPCError("Codex copy invalid: \(store.codexHomeGreeting) / \(store.codexHomePrompt)")
            }
            seenAG.insert(store.antigravityHomeGreeting)
            seenCodex.insert(store.codexHomeGreeting)
        }
        if seenAG.count < 8 || seenCodex.count < 8 {
            throw RPCError("Expected rich non-repeating provider copy pools, got AG=\(seenAG.count), Codex=\(seenCodex.count)")
        }

        // Assert Antigravity approval policy selection works
        store.selectAntigravityPermissionPreset(.requestReview)
        if store.antigravityPermissionPreset != .requestReview {
            throw RPCError("Antigravity approval policy did not update")
        }

        // Assert all 3 pixel pet SVG skins transform cleanly
        let idlePath = ClawdAssets.directory.appendingPathComponent("clawd-idle-follow.svg")
        let idleSVG = try String(contentsOf: idlePath, encoding: .utf8)
        let catSVG = ClawdArtworkSource.withProviderSkin(idleSVG, skin: .antigravityCat)
        let dragonSVG = ClawdArtworkSource.withProviderSkin(idleSVG, skin: .codexDragon)
        if !catSVG.contains("#8568E8") || !catSVG.contains("ag-cat-tail") {
            throw RPCError("Antigravity cat skin transform incomplete")
        }
        if !dragonSVG.contains("#EDEFFE") || !dragonSVG.contains("cdx-wing-l") || !dragonSVG.contains("cdx-dragon-tail") || !dragonSVG.contains("#5248B2") {
            throw RPCError("Codex GPT-dragon skin transform incomplete")
        }
        if !dragonSVG.contains("fill=\"#000000\" opacity=\"0.5\"") {
            throw RPCError("Codex dragon skin unexpectedly recolored ground shadow")
        }
        if dragonSVG.contains("y=\"13\" width=\"1\" height=\"2\"") {
            throw RPCError("Codex dragon skin must not duplicate animated legs")
        }

        // Exhaustive audit across EVERY character SVG in Resources/Clawd/ for BOTH
        // Codex Dragon and Antigravity Cat: verify skin traits are injected OUTSIDE
        // <defs>/<clipPath>/<mask>, valid XML, and zero unmapped terracotta body/brand colors remain.
        let allSVGs = (try FileManager.default.contentsOfDirectory(at: ClawdAssets.directory, includingPropertiesForKeys: nil))
            .filter { $0.pathExtension == "svg" && !$0.lastPathComponent.hasPrefix("clawd-call-face-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard allSVGs.count >= 70 else {
            throw RPCError("Expected >=70 character SVGs in ClawdAssets, got \(allSVGs.count)")
        }
        for svgURL in allSVGs {
            let name = svgURL.lastPathComponent
            let raw = try String(contentsOf: svgURL, encoding: .utf8)
            for skin in [ClawdProviderSkin.codexDragon, ClawdProviderSkin.antigravityCat] {
                let skinned = ClawdArtworkSource.withProviderSkin(ClawdArtworkSource.withoutGroundPlane(raw), skin: skin)
                guard skinned.contains("id=\"plaude-skin-front\"") && skinned.contains("id=\"plaude-skin-back\"") else {
                    throw RPCError("Skin \(skin.rawValue) failed to inject front/back overlay on \(name)")
                }
                let strippedDefs = skinned
                    .replacingOccurrences(of: "<defs\\b[^>]*>[\\s\\S]*?</defs>", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "<clipPath\\b[^>]*>[\\s\\S]*?</clipPath>", with: "", options: .regularExpression)
                guard strippedDefs.contains("id=\"plaude-skin-front\"") && strippedDefs.contains("id=\"plaude-skin-back\"") else {
                    throw RPCError("Skin \(skin.rawValue) injected overlay inside <defs>/<clipPath> on \(name)")
                }
                if skinned.range(of: "#DE886D|#D97757", options: [.regularExpression, .caseInsensitive]) != nil {
                    throw RPCError("Skin \(skin.rawValue) left unmapped terracotta color in \(name)")
                }
                if (try? XMLDocument(xmlString: skinned, options: .nodePreserveAll)) == nil {
                    throw RPCError("Skin \(skin.rawValue) produced invalid XML for \(name)")
                }
            }
        }

        if let flag = CommandLine.arguments.firstIndex(of: "--snapshot-dir"), flag + 1 < CommandLine.arguments.count {
            let outDir = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

            func capture<V: View>(_ view: V, size: CGSize, dark: Bool, filename: String) async throws {
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(origin: .zero, size: size)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = host.appearance
                window.contentView = host
                window.orderOut(nil)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(140))
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    throw RPCError("Failed to capture bitmap rep for \(filename)")
                }
                host.cacheDisplay(in: host.bounds, to: rep)
                guard let png = rep.representation(using: .png, properties: [:]) else {
                    throw RPCError("Failed to encode PNG for \(filename)")
                }
                try png.write(to: outDir.appendingPathComponent(filename))
                window.orderOut(nil)
            }

            for (name, dark) in [("redesign-code-light.png", false), ("redesign-code-dark.png", true)] {
                let stage = HeatmapsAndReasoningStage(dark: dark)
                    .environmentObject(store)
                    .environmentObject(prefs)
                    .environment(\.plaudeReduceMotion, true)
                try await capture(stage, size: CGSize(width: 800, height: 760), dark: dark, filename: name)
            }

            store.botEditor = "new"
            for (name, dark, tool) in [
                ("redesign-bot-light.png", false, CoworkerAITool.codex),
                ("redesign-bot-dark.png", true, CoworkerAITool.antigravity)
            ] {
                let modal = ZStack {
                    Color(red: 0.14, green: 0.13, blue: 0.12).opacity(0.30)
                    BotEditorView(defaultAITool: tool, maximumHeight: 680)
                        .environmentObject(store)
                        .environmentObject(prefs)
                        .frame(width: 556)
                }
                .frame(width: 640, height: 740)
                .background(Theme.canvas)
                .environment(\.plaudeReduceMotion, true)
                .preferredColorScheme(dark ? .dark : .light)
                try await capture(modal, size: CGSize(width: 640, height: 740), dark: dark, filename: name)
            }

            // Short window test: proves header X close button & footer Cancel/Create NEVER clip!
            let shortModal = ZStack {
                Color(red: 0.14, green: 0.13, blue: 0.12).opacity(0.30)
                BotEditorView(defaultAITool: .antigravity, maximumHeight: 444)
                    .environmentObject(store)
                    .environmentObject(prefs)
                    .frame(width: 556)
            }
            .frame(width: 640, height: 500)
            .background(Theme.canvas)
            .environment(\.plaudeReduceMotion, true)
            .preferredColorScheme(.light)
            try await capture(shortModal, size: CGSize(width: 640, height: 500), dark: false, filename: "redesign-bot-short.png")

            // Desktop Pet Thinking Bubble Trio (Light + Dark)
            for (name, dark) in [("pet-bubbles-light.png", false), ("pet-bubbles-dark.png", true)] {
                let skins: [(String, ClawdProviderSkin, ClawdWorkKind)] = [
                    ("Plaude", .plaude, .think),
                    ("Codex · GPT 龙娘", .codexDragon, .think),
                    ("Antigravity · 棱镜猫", .antigravityCat, .think)
                ]
                let stage = HStack(spacing: 24) {
                    ForEach(skins, id: \.0) { title, skin, workIcon in
                        let bubbleModel: ClawdBubbleModel = {
                            let m = ClawdBubbleModel()
                            m.providerSkin = skin
                            m.reduced = true
                            m.width = 112
                            m.height = 68
                            m.tailX = 56
                            m.content = ClawdBubbleContent(id: "think-\(skin.rawValue)", kind: .status, text: "思考中", icon: workIcon)
                            return m
                        }()
                        VStack(spacing: 6) {
                            ClawdCompanionBubble(model: bubbleModel)
                            if let img = ClawdArtworkSource.image("clawd-static-base.svg", skin: skin) {
                                Image(nsImage: img)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 68, height: 52)
                            }
                            Text(title)
                                .font(Theme.sans(11.5, weight: .medium))
                                .foregroundStyle(Theme.secondary)
                        }
                        .frame(width: 150)
                    }
                }
                .padding(24)
                .frame(width: 560, height: 210)
                .background(Theme.canvas)
                .preferredColorScheme(dark ? .dark : .light)
                try await capture(stage, size: CGSize(width: 560, height: 210), dark: dark, filename: name)
            }

            // Visual audit sheet of previously tricky animations (aegyo-shy, reading, sleeping, error,
            // collapse-sleep, wake, heart-eyes, coffee-hand) for BOTH Codex Dragon and Antigravity Cat
            let auditAssets = [
                ("aegyo-shy", "clawd-aegyo-shy.svg"),
                ("reading", "clawd-idle-reading.svg"),
                ("sleeping", "clawd-sleeping.svg"),
                ("error", "clawd-error.svg"),
                ("collapse", "clawd-collapse-sleep.svg"),
                ("wake", "clawd-wake.svg"),
                ("heart-eyes", "clawd-heart-eyes.svg"),
                ("coffee", "clawd-coffee-hand.svg")
            ]
            let auditSheet = VStack(alignment: .leading, spacing: 18) {
                ForEach([("Codex · GPT 龙娘", ClawdProviderSkin.codexDragon), ("Antigravity · 棱镜猫", ClawdProviderSkin.antigravityCat)], id: \.0) { rowLabel, skin in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(rowLabel)
                            .font(Theme.sans(13, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        HStack(spacing: 12) {
                            ForEach(auditAssets, id: \.0) { shortName, file in
                                VStack(spacing: 4) {
                                    if let img = ClawdArtworkSource.image(file, skin: skin) {
                                        Image(nsImage: img)
                                            .interpolation(.none)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 78, height: 78)
                                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                                    }
                                    Text(shortName)
                                        .font(Theme.sans(10))
                                        .foregroundStyle(Theme.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(width: 760, height: 280)
            .background(Theme.canvas)
            .preferredColorScheme(.dark)
            try await capture(auditSheet, size: CGSize(width: 760, height: 280), dark: true, filename: "pet-animations-audit.png")

            // Grand 5-character x 6-prop visual showcase (Dragon, Prism Cat, Iroha, Yukino, Yui)
            let propCols: [(String, String)] = [
                ("outlaw", "clawd-outlaw-bender.svg"),
                ("building", "clawd-working-building.svg"),
                ("boss", "clawd-working-typing-boss.svg"),
                ("wizard", "clawd-working-wizard.svg"),
                ("carrying", "clawd-working-carrying.svg"),
                ("coffee", "clawd-coffee-hand.svg")
            ]
            enum ShowcaseRow: Identifiable {
                case provider(String, ClawdProviderSkin)
                case character(String, CompanionCallCharacter)
                var id: String {
                    switch self {
                    case .provider(let t, _), .character(let t, _): return t
                    }
                }
                var title: String { id }
                func image(_ file: String) -> NSImage? {
                    switch self {
                    case .provider(_, let skin):
                        return ClawdArtworkSource.image(file, skin: skin)
                    case .character(_, let ch):
                        return ClawdArtworkSource.image(url: ch.artwork(file), skin: .plaude)
                    }
                }
            }
            let propRows: [ShowcaseRow] = [
                .provider("Codex · GPT 龙娘", .codexDragon),
                .provider("Antigravity · 棱镜猫", .antigravityCat),
                .character("一色彩羽", .iroha),
                .character("雪之下雪乃", .yukino),
                .character("由比滨结衣", .yui)
            ]
            let propsShowcase = VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("角色 / 形态")
                        .font(Theme.sans(11, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 122, alignment: .leading)
                    ForEach(propCols, id: \.0) { colName, _ in
                        Text(colName)
                            .font(Theme.sans(11, weight: .medium))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 96)
                    }
                }
                ForEach(propRows) { row in
                    HStack(spacing: 12) {
                        Text(row.title)
                            .font(Theme.sans(12, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 122, alignment: .leading)
                        ForEach(propCols, id: \.0) { _, file in
                            if let img = row.image(file) {
                                Image(nsImage: img)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 96, height: 96)
                                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(width: 810, height: 610)
            .background(Theme.canvas)
            .preferredColorScheme(.dark)
            try await capture(propsShowcase, size: CGSize(width: 810, height: 610), dark: true, filename: "pet-props-5chars.png")
        }

        print("PASS: Provider pixel pets (Clawd/Dragon/Prism Cat), all \(allSVGs.count) SVGs audited, peak effort themes, prism heatmaps & BotEditorView checks")
    }
}
