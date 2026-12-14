import Foundation

enum CuetTurnTools {
    static func labels(_ value: String) -> [String] {
        value.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func referencesPointer(_ text: String) -> Bool {
        text.range(of: #"(?i)鼠标(?:指针)?(?:所)?(?:指|这里|这儿|下面|旁边|位置|所在)|光标(?:这里|这儿|处|旁边)|under (?:my |the )?(?:cursor|pointer|mouse)|where i.am pointing|カーソルの"#, options: .regularExpression) != nil
    }

    struct PhraseReceipt: Equatable {
        let phrase: String
        let title: String
    }
}

extension CuetOrigin {
    func sameChannel(as other: CuetOrigin) -> Bool {
        channel == other.channel && profile == other.profile
    }
}

extension PiriShortcutPhraseStore {
    /// Adapted from Atticus shortcut_name, shortcut_grounded and learn.
    /// Open named apps directly. For other tasks remember only the user's
    /// original wording and re-enter Piri, never persist model-generated shell.
    func learn(_ args: [String: Any], user: String, in scope: CuetOrigin, toolbox: DesktopToolbox,
               valid: @escaping () -> Bool) async -> PiToolResult {
        guard valid(), let phrase = args["phrase"] as? String, Self.grounded(phrase, in: user),
              ["apps", "shortcut", "request"].filter({ args[$0] != nil }).count == 1 else {
            return .init(text: "请用用户原话里的触发短语和对应任务。", ok: false)
        }
        let plan: Plan
        if let task = args["request"] as? String, user.contains(task), task != user, task != phrase {
            plan = .request(task)
        } else if let apps = args["apps"] as? String {
            let names = CuetTurnTools.labels(apps)
            guard names.allSatisfy({ user.localizedCaseInsensitiveContains($0) }),
                  let targets = toolbox.phraseApps(names) else {
                return .init(text: "没有核对到所有应用。请用 request 保存原话中的完整任务。", ok: false)
            }
            plan = .open(targets)
        } else if let name = args["shortcut"] as? String, user.localizedCaseInsensitiveContains(name),
                  await toolbox.hasUniqueShortcut(name) {
            plan = .shortcut(name)
        } else {
            return .init(text: "还没有核对到对应的原话或系统快捷指令。", ok: false)
        }
        guard valid() else { return .init(text: "本次请求已结束。", ok: false) }
        do {
            try apply(.bind(phrase: phrase, plan: plan), profile: scope.profile, channel: scope.channel)
            return .init(text: "已记住「\(phrase)」对应的操作：\(plan.title)。本次没有执行。")
        } catch { return .init(text: error.localizedDescription, ok: false) }
    }
}
