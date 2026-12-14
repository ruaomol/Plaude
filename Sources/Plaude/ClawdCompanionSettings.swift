import AppKit
import SwiftUI
import PiKit

extension AppStore {
    var companionWorkspace: String {
        let path = companionConfiguration["workspace"].string
        return path.isEmpty ? PiRuntime.workspace.path:path
    }
    func companionService(_ action: String, fields: [String: JSON] = [:]) async throws -> JSON {
        var input = fields; input["action"] = .string(action); input["profile"] = .string(profile)
        return try await companionSettingsRequest(input, timeout: action == "clean" ? 120:30)
    }
    func refreshCompanionConfiguration(protecting ids: [String] = [], maintenance: Bool = false) async {
        guard !companionSettingsBusy else { return }
        companionSettingsBusy = true; let requestedProfile = profile
        defer { companionSettingsBusy = false }
        do {
            let config = try await companionService("get")
            let history = try await companionService("history")
            guard profile == requestedProfile else { return }
            companionConfiguration = config; companionHistoryState = history; companionSettingsError = nil
            let days = (config["retentionDays"].integer ?? 0)
            if maintenance, days > 0 {
                let preview = try await companionService("preview", fields: ["days": .number(Double(days)), "protected": .array(ids.map(JSON.string))])
                if (preview["count"].integer ?? 0) > 0 { try await cleanCompanionHistory(preview, protecting: ids) }
            }
        } catch { if profile == requestedProfile { companionSettingsError = error.localizedDescription } }
    }
    @discardableResult
    func saveCompanionConfiguration(_ patch: [String: JSON], session: String? = nil) async -> Bool {
        guard !companionSettingsBusy else { return false }
        companionSettingsBusy = true; let requestedProfile = profile
        defer { companionSettingsBusy = false }
        do {
            var fields: [String: JSON] = ["patch": .object(patch), "revision": companionConfiguration["revision"]]
            if let session { fields["sessionID"] = .string(session) }
            let confirmed = try await companionService("save", fields: fields)
            guard profile == requestedProfile else { return false }
            companionConfiguration = confirmed; companionSettingsError = nil
            return true
        } catch { if profile == requestedProfile { companionSettingsError = error.localizedDescription } }
        return false
    }
    func chooseCompanionWorkspace(session: String?) {
        guard !companionChoosingWorkspace else { return };companionChoosingWorkspace=true
        let requestedProfile=profile
        let picker = NSOpenPanel(); picker.canChooseDirectories = true; picker.canChooseFiles = false
        picker.allowsMultipleSelection = false; picker.canCreateDirectories = true
        picker.directoryURL = URL(fileURLWithPath: companionWorkspace)
        picker.begin { [weak self] result in
            Task { @MainActor in
                guard let self else { return };self.companionChoosingWorkspace=false
                guard self.profile == requestedProfile,result == .OK,let path=picker.url?.path else { return }
                await self.saveCompanionConfiguration(["workspace":.string(path)],session:session)
            }
        }
    }
    func cleanCompanionHistory(_ preview: JSON, protecting ids: [String]) async throws {
        let result = try await companionService("clean", fields: ["days": preview["days"], "token": preview["token"], "protected": .array(ids.map(JSON.string))])
        for bundle in result["bundles"].array {
            let path = URL(fileURLWithPath: bundle["path"].string).standardizedFileURL.resolvingSymlinksInPath()
            guard path.path.hasPrefix(PiRuntime.home.path + "/"), path.pathExtension == "plaude-history" else { throw RPCError("历史文件夹身份不匹配") }
            var trashed: NSURL?
            try FileManager.default.trashItem(at: path, resultingItemURL: &trashed)
            companionHistoryState = try await companionService("trashed", fields: ["key": bundle["key"], "trashPath": .string(trashed?.path ?? "")])
        }
        companionHistoryState = try await companionService("history")
        if isConnected { await refreshSessions() }
    }
    func restoreCompanionHistory(_ bundle: JSON) async {
        guard !companionSettingsBusy else { return }; companionSettingsBusy = true
        defer { companionSettingsBusy = false }
        do {
            let original = URL(fileURLWithPath: bundle["path"].string).standardizedFileURL
            guard original.path.hasPrefix(PiRuntime.home.path + "/"), original.pathExtension == "plaude-history" else { throw RPCError("历史文件夹身份不匹配") }
            if !FileManager.default.fileExists(atPath: original.path) {
                let trash = URL(fileURLWithPath: bundle["trashPath"].string).standardizedFileURL
                guard trash.lastPathComponent == original.lastPathComponent,
                      trash.pathComponents.contains(".Trash"), !trash.pathComponents.contains("..") else { throw RPCError("请从废纸篓放回历史文件夹后重试") }
                try FileManager.default.moveItem(at: trash, to: original)
            }
            _ = try await companionService("restore", fields: ["key": bundle["key"]])
            companionHistoryState = try await companionService("history"); companionSettingsError = nil
            if isConnected { await refreshSessions() }
        } catch { companionSettingsError = error.localizedDescription }
    }
}

/// Model and advanced panes keep the existing profile/revision-fenced Pi acknowledgement.
struct ClawdCompanionSettings: View {
    enum Page { case models, advanced }
    @Environment(\.locale) private var locale
    @ObservedObject var store: AppStore
    var session: String?
    var locked = false
    var page: Page
    @ViewState private var historyPreview: JSON = .null
    @ViewState private var pendingDays = 0
    private var config: JSON { store.companionConfiguration }
    private func text(_ value: String) -> String { InterfaceLanguage.text(value, locale: locale.identifier) }
    private func save(_ key: String, _ value: JSON, currentSession: Bool = true) {
        Task { await store.saveCompanionConfiguration([key: value], session: currentSession ? session : nil) }
    }
    private func choose(_ title: String, value: String, entries: [(String, String)], select: @escaping (String) -> Void) -> some View {
        ReferenceMenuButton(accessibilityLabel: text(title), items: entries.map { .init(id: $0.0, title: text($0.1), checked: $0.0 == value) }, minimumWidth: 230, onSelect: select) {
            HStack(spacing: 5) {
                Text(text(entries.first(where: { $0.0 == value })?.1 ?? "跟随默认")).lineLimit(1)
                CDSIcon(symbol: "CaretDown", size: 12)
            }.font(Theme.sans(13)).frame(maxWidth: 220, alignment: .trailing)
        }
    }
    private func models(_ track: String) -> some View {
        let key = track + "Model"
        let selected = config[key].string
        var choices = [("", PlaudeEdition.isPublic && track == "call" ? "选择模型" : "跟随默认")] + store.companionModelChoices(session).map { choice -> (String, String) in
            guard track == "call", let vision = choice.supportsImages else { return (choice.id, choice.displayName) }
            return (choice.id, choice.displayName + " · " + text(vision ? "支持看图" : "仅文字"))
        }
        if !choices.contains(where: { $0.0 == selected }) { choices.append((selected, selected)) }
        let title = track == "call" ? "实时通话模型" : track == "foreground" ? "桌宠聊天模型" : "任务模型"
        return VStack(spacing: 0) {
            ClawdSettingsRow(title) {
                choose(title, value: selected, entries: choices) { save(key, .string($0), currentSession: false) }
            }
            if track != "call" {
                ClawdSettingsRow(track == "foreground" ? "聊天思考深度" : "任务思考深度") {
                    choose("思考深度", value: config[track + "Effort"].string,
                        entries: (track == "background" ? [("", "跟随默认")] : []) + [("none", "关闭"), ("low", "低"), ("medium", "中"), ("high", "高"), ("max", "最高")]) { save(track + "Effort", .string($0), currentSession: false) }
                }
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch page {
            case .models:
                models("foreground")
                models("call")
                models("background")
            case .advanced:
                ClawdSettingsRow("操作权限") {
                    SettingsSegments(selection: Binding(get: { config["access"].string }, set: { save("access", .string($0)) }),
                        options: [.init(value: "read-only", title: "仅查看"), .init(value: "workspace-write", title: "文件夹内"), .init(value: "full", title: "完全访问")])
                }
                ClawdSettingsRow("保存位置") {
                    ReferenceMenuButton(accessibilityLabel: text("保存位置"), items: [.init(id: "choose", title: text("选择文件夹")), .init(id: "default", title: text("恢复默认工作区"))], onSelect: {
                        if $0 == "choose" { store.chooseCompanionWorkspace(session: session) }
                        else { save("workspace", config["defaultWorkspace"]) }
                    }) {
                        HStack(spacing: 5) {
                            CDSIcon(symbol: "Folder", size: 13)
                            Text(store.companionWorkspace == config["defaultWorkspace"].string ? text("默认") : URL(fileURLWithPath: store.companionWorkspace).lastPathComponent).lineLimit(1)
                            CDSIcon(symbol: "CaretDown", size: 12)
                        }.font(Theme.sans(13)).frame(maxWidth: 220, alignment: .trailing)
                    }.help(store.companionWorkspace)
                }
                ClawdSettingsRow("附带当前窗口") {
                    ClawdSettingsToggle("附带当前窗口", value: Binding(get: { config["screenContext"] == .bool(true) }, set: { save("screenContext", .bool($0)) }))
                }
                ClawdSettingsRow("操作时显示边框") {
                    ClawdSettingsToggle("操作时显示边框", value: Binding(get: { config["observationFrame"] == .bool(true) }, set: { save("observationFrame", .bool($0)) }))
                }
                ClawdSettingsRow("保留聊天") {
                    choose("保留聊天", value: String(config["retentionDays"].integer ?? 0), entries: [(0, "永久保留"), (1, "1 天"), (7, "7 天"), (14, "14 天"), (30, "30 天"), (60, "60 天")].map { (String($0.0), $0.1) }) { value in
                        pendingDays = Int(value) ?? 0
                        Task {
                            do { historyPreview = try await store.companionService("preview", fields: ["days": .number(Double(pendingDays)), "protected": .array(session.map { [.string($0)] } ?? [])]) }
                            catch { store.companionSettingsError = error.localizedDescription }
                        }
                    }
                }
                if !historyPreview.isNull {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(text("将归档到废纸篓的对话：") + String(historyPreview["count"].integer ?? 0)).font(Theme.sans(12))
                        ForEach(Array(historyPreview["sessions"].array.prefix(5).enumerated()), id: \.offset) { _, item in
                            Text(item["title"].string).font(Theme.sans(12)).lineLimit(1).foregroundStyle(Theme.quiet)
                        }
                        HStack {
                            Button(text("取消")) { historyPreview = .null }.buttonStyle(ClawdButtonStyle())
                            Spacer()
                            Button(text("确认保留期限")) { Task {
                                let preview = historyPreview
                                await store.saveCompanionConfiguration(["retentionDays": .number(Double(pendingDays))], session: session)
                                guard store.companionSettingsError == nil else { return }
                                do {
                                    if (preview["count"].integer ?? 0) > 0 { try await store.cleanCompanionHistory(preview, protecting: session.map { [$0] } ?? []) }
                                    historyPreview = .null
                                } catch { store.companionSettingsError = error.localizedDescription }
                            } }.buttonStyle(ClawdButtonStyle())
                        }
                    }.padding(.vertical, 12)
                }
                if !store.companionHistoryState["bundles"].array.isEmpty {
                    ClawdSettingsDisclosure("已归档对话", id: "companion.settings.archived") {
                        ForEach(Array(store.companionHistoryState["bundles"].array.enumerated()), id: \.offset) { _, bundle in
                            HStack {
                                Text(bundle["title"].string).font(Theme.sans(13)).lineLimit(1); Spacer()
                                Button(text("恢复")) { Task { await store.restoreCompanionHistory(bundle) } }.buttonStyle(ClawdButtonStyle())
                            }.padding(.vertical, 8)
                        }
                    }
                }
            }
            if let error = store.companionSettingsError { Text(text(error)).font(Theme.sans(12)).foregroundStyle(Theme.activity).padding(.top, 10) }
        }.disabled(locked || store.companionSettingsBusy || store.companionChoosingWorkspace || config.isNull)
            .task(id: store.profile) { await store.refreshCompanionConfiguration() }
            .task(id: store.isConnected ? store.profile : nil) {
                if page == .models { await store.refreshCompanionModels() }
            }
            .accessibilityIdentifier("clawd.companion.settings")
    }
}
