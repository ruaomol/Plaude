import Foundation

/// Fast path for a single explicitly requested, visible Mac control. Other requests
/// continue through the existing desktop workflow with its own confirmation rules.
enum PiriDesktopClickIntent: Equatable {
    case indicated
    case named(String)

    var description: String {
        switch self {
        case .named(let label): label
        case .indicated: "圈选的控件"
        }
    }

    struct Candidate {
        let id: String
        let label: String
        let bounds: CGRect
    }

    @MainActor func resolve(_ controls: [Candidate], region: CGRect?) -> Candidate? {
        guard self != .indicated || region != nil else { return nil }
        let matches = controls.filter { control in
            guard control.bounds.width >= 8, control.bounds.height >= 8,
                  region?.contains(control.bounds) ?? true else { return false }
            if case .named(let label) = self {
                return PiriVoiceWriteback.controlLabelMatches(label, role: "AXButton", names: [control.label])
            }
            return true
        }
        guard matches.count == 1, let match = matches.first, Self.canUseFastPath(match.label) else { return nil }
        return match
    }

    static func parse(_ request: String) -> Self? {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".。!！"))
        if text.range(of: #"(?i)^(?:(?:请|帮我|替我)?(?:点(?:击)?(?:一下)?|按(?:一下)?)(?:它|这个|这里|刚才那个)|(?:please )?click (?:it|that)|(?:それ|そこ)をクリック(?:して)?)$"#,
                      options: .regularExpression) != nil { return .indicated }
        guard text.utf16.count <= 100, !text.contains(where: \.isNewline),
              text.range(of: #"[;；,，。?？!！]|(?i:\b(?:and|then|after)\b)|然后|接着|再点|并且|并(?:点击|打开|关闭|发送|输入|提交)|次に"#,
                         options: .regularExpression) == nil else { return nil }
        let patterns = [
            #"^(?:请|帮我|替我)?(?:点击|点一下|按一下)[「『“"']?(.+?)[」』”"']?(?:按钮|控件|菜单项|链接|标签页)$"#,
            #"^(?:请|帮我|替我)?(?:点击|点一下|按一下)[「『“"'](.+?)[」』”"']$"#,
            #"(?i)^(?:please )?click (?:the )?[「『“"']?(.+?)[」』”"']? (?:button|control|menu item|link|tab)$"#,
            #"^[「『“"']?(.+?)[」』”"']?(?:ボタン|項目|リンク)をクリック(?:して)?$"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let label = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            if canUseFastPath(label) { return .named(label) }
        }
        return nil
    }

    /// A fast click is not an alternate path around existing confirmation/checkout logic.
    static func canUseFastPath(_ label: String) -> Bool {
        guard (1...65).contains(label.utf16.count) else { return false }
        return label.range(of: #"(?i)(?:删除|清空|移除|抹掉|丢弃|退出|关闭|清除|停用|撤销|替换|覆盖|登录|注销|拒绝|取消|同意|确定|继续|退订|投递|转发|保存|导入|运行|执行|重置|重启|关机|连接|启用|添加|创建|新建|完成|下一步|許可|同意|実行|保存|삭제|결제|보내기|发送|发布|提交|付款|支付|购买|下单|授权|允许|分享|共享|确认|同意|订阅|安装|卸载|转账|汇款|签署|接受|無効|削除|送信|公開|購入|支払|許可|確認|共有|\b(?:delete|erase|remove|replace|overwrite|quit|close|discard|enable|disable|reset|restart|run|execute|save|cancel|deny|continue|next|create|add|log in|log out|connect|clear|done|grant|forward|send|post|publish|submit|pay|purchase|buy|order|approve|allow|authorize|share|confirm|agree|subscribe|install|uninstall|transfer|sign|accept|ok)\b)"#,
                           options: .regularExpression) == nil
    }
}
