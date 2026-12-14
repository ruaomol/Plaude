import Foundation

/// Only a short imperative can bypass planning. Mentions, questions about
/// scrolling, named panes, end-of-page searches and compound goals stay in Pi.
struct CuetScrollIntent: Equatable {
    let up: Bool
    let inspect: Bool

    static func parse(_ request: String) -> Self? {
        let text = request.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard text.count <= 100,
              text.range(of: #"不要|别滚|不用|不能|不要再|别再|别滑|不要动|怎么|如何|是否|一直|到底|顶部|最下|最上|\b(?:not|never|don['’]t|how|until|bottom|top)\b"#, options: .regularExpression) == nil else { return nil }
        let lead = #"(?:请|请你|你|应该|帮我|给我|麻烦|再|现在|操作界面|在当前窗口|这个界面|直接|往后)*"#
        let action = #"(?:(?:向|往)?[上下](?:滚动|滚|翻|滑动|滑)|滚动|滾動|下翻|上翻)(?:一下|一点|一页|一屏|页面|界面)?"#
        let look = #"(?:看看|看下|看一下|查看一下|瞧瞧)"#
        let zh = text.filter { !$0.isWhitespace }
        let clause = zh.split(whereSeparator: { "，,。".contains($0) }).last.map(String.init) ?? zh
        let chinese = clause.range(of: "^" + lead + action + "(?:" + look + ")?(?:吧|呀)?$", options: .regularExpression) != nil
        if chinese {
            let inspect = clause.range(of: look, options: .regularExpression) != nil
            if clause != zh {
                let prefix = String(zh.dropLast(clause.count))
                guard inspect, prefix.range(of: #"后面|上面|下面|前面|刚才"#, options: .regularExpression) != nil,
                      prefix.range(of: #"滚动|点击|打开|操作|输入|发送|然后|接着"#, options: .regularExpression) == nil else { return nil }
            }
            return .init(up: clause.contains("上"), inspect: inspect)
        }
        guard text.range(of: #"^(?:(?:please|(?:could|can|would) you) )*(?:scroll|page) (?:up|down)(?: (?:a bit|once|one page))?(?: and (?:look|check|take a look))?$"#, options: .regularExpression) != nil else { return nil }
        return .init(up: text.contains(" up"), inspect: text.contains(" and "))
    }

    func reply(_ evidence: CuetActionEvidence.Receipt?, english: Bool) -> String {
        switch evidence {
        case .shifted, .changed:
            return english ? (up ? "Scrolled up." : "Scrolled down.") : (up ? "已向上滚动。" : "已向下滚动。")
        case .unchanged, .circling:
            return english ? "The visible content didn't move." : "已发送滚动，没看到内容移动。"
        case .dispatched:
            return english ? "I sent the scroll but couldn't verify the result." : "已发送滚动，暂时没能核对结果。"
        default:
            return english ? "I couldn't confirm the scroll." : "未能确认滚动结果。"
        }
    }
}

/// Plip screen_context.signature/content_signature + companion._circling, adapted
/// to Piri's same-turn AX snapshots. No text values, pixels or hashes leave the turn.
struct CuetActionEvidence {
    struct Snapshot: Equatable {
        let process: pid_t
        let window: Int
        let content: Int?
        let viewport: Int?
        init(process: pid_t, window: Int, controls: [String], values: [Int] = [], viewport: Int? = nil) {
            self.viewport = viewport
            self.process = process
            self.window = window
            // Ignore clock churn and AX ordering, but preserve edits (including
            // numeric values) independently of the control's display label.
            let names = controls.map { $0.replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression) }
            content = names.isEmpty && values.isEmpty ? nil : [names.sorted().hashValue, values.sorted().hashValue].hashValue
        }
    }

    enum Receipt: String, Codable, Sendable {
        case withheld = "已跳过过期输入"
        case reused = "已拦截重复操作"
        case relocate = "目标已变化，未发送输入"
        case verified = "已核对控件状态"
        case written = "已核对输入框文字"
        case shifted = "回读画面有变化"
        case dispatched = "已发出输入，未核实结果"
        case uncertain = "输入送达待核对"
        case changed = "已回读，窗口内容有变化"
        case unchanged = "已回读，未发现控件变化"
        case switched = "已回读，窗口已切换"
        case circling = "多次回到同一画面"

        var skipped: Bool { self == .withheld || self == .reused }
        var needsReview: Bool { self == .uncertain || self == .dispatched || self == .circling || self == .unchanged }
        var consumedInput: Bool { self != .relocate && self != .withheld }

    }

    /// A request to click once is consumed by delivery, even if the
    /// target disappears, changes label or opens a different window.
    static func oneActivation(_ request: String) -> Bool {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard text.count <= 120, !PiriDesktopRoute.isSequence(text),
              text.range(of: #"(?i)[，,。;；、\n]|然后|接着|再|并|之后|看看|告诉|分别|依次|每个|所有|多次|[二两三四五六七八九十几多]\s*[次下]|[0-9]+\s*[次下]|\b(?:and|then|until|twice|times|each|both|every|all|after|repeat|tell|check|verify)\b"#,
                         options: .regularExpression) == nil else { return false }
        if text.range(of: #"^(?:请|麻烦|你|帮我|替我|给我|现在|直接|只需|就)*(?:把|将|在).{1,36}?(?:点击|点按|点一下|单击|双击)(?:一下|吧)?$"#, options: .regularExpression) != nil { return true }
        return text.range(of: #"(?i)^(?:(?:请|麻烦|你|帮我|替我|给我|现在|直接|只需|就)\s*)*(?:点(?:击|一下|开|按)?(?!歌|一首|播|餐)|按一下|单击|双击|右键(?:点击)?)\s*\S+|^(?:(?:please|(?:can|could|would) you)\s+)*(?:(?:double|right|single|left)[ -]?)?(?:click|tap|press)\s+\S+|をクリック(?:して)?$"#,
                          options: .regularExpression) != nil
    }

    static func isActivation(_ kind: String) -> Bool {
        ["click", "press", "right_click", "double_click"].contains(kind)
    }

    private(set) var stopped: String?

    /// Only actual input updates the trajectory. A read-only observation or
    /// another model call cannot turn an uncertain delivery into permission.
    mutating func settle(kind: String, request: String, receipt: Receipt) -> String? {
        let activation = Self.isActivation(kind)
        let single = activation && Self.oneActivation(request)
        if kind == "scroll", let intent = CuetScrollIntent.parse(request), !intent.inspect, receipt != .uncertain {
            stopped = intent.reply(receipt, english: PiriReplyLanguage.detect(in: request) == "en")
            return stopped
        }
        // An ambiguous result is a reason to observe the original window, not
        // to terminate a compound task or invalidate an unrelated next target.
        guard single else { return stopped }
        let english = PiriReplyLanguage.detect(in: request) == "en"
        if receipt == .uncertain {
            stopped = english ? "I couldn't confirm delivery, so I stopped without repeating the input."
                : "没能确认输入是否送达，已停止，未重复操作。"
        } else if receipt == .circling {
            stopped = english ? "I stopped after returning to the same screen. The result is still unverified."
                : "已多次回到相同画面，停止重复点击，结果待核对。"
        } else if single {
            if receipt == .verified {
                stopped = english ? "Clicked and verified the control." : "已点击并核对控件状态。"
            } else {
                stopped = english ? "I sent the click." : "已发送点击。"
            }
        }
        return stopped
    }

    func suppressed(request: String) -> PiToolResult {
        let english = PiriReplyLanguage.detect(in: request) == "en"
        let text = english
            ? "The previous input was sent; no duplicate was sent. Check the latest observation against the request. If more is needed, locate a distinct next target."
            : "前一步已经发出，本次没有重复点击。请对照最新画面和原请求；还没完成时，重新定位不同的下一步。"
        return .init(text: text, evidence: .reused)
    }

    private struct Visit: Hashable {
        let process: pid_t
        let window: Int
        let content: Int
    }
    private var visits: [Visit: Int] = [:]
    private var steps: [(String, Receipt)] = []

    /// Carry the last few outcomes across Pi's folding of obsolete frames. No
    /// positions, tool arguments, typed text or stale indices can be replayed.
    mutating func progress(_ kind: String, _ receipt: Receipt) -> String {
        let verbs = ["scroll": "滚动", "type": "输入", "set_text": "填写", "press": "按下",
                     "click": "点击", "right_click": "右键点击", "double_click": "双击", "key": "按键", "drag": "拖动"]
        steps.append((verbs[kind] ?? "操作", receipt))
        if steps.count > 4 { steps.removeFirst() }
        let path = steps.map { $0.0 + "（" + $0.1.rawValue + "）" }.joined(separator: " → ")
        let next: String
        switch receipt {
        case .uncertain, .dispatched: next = "先只读核实同一窗口，勿重发输入。"
        case .unchanged, .circling: next = "勿重发。核对目标值、滚动区域或新窗口，必要时换观察方式。"
        case .written: next = "文字已匹配，勿再填写。提交结果需另行核对。"
        default: next = "先核对上一步与原目标。已满足就直接结束，勿换位置复点。仅继续原请求中不同的下一步。"
        }
        return "最近操作：" + path + "。" + next
    }

    mutating func record(before: Snapshot?, after: Snapshot?, dispatched: Bool) -> Receipt {
        guard dispatched else { return .uncertain }
        guard let before, let after, before.process == after.process else { return .dispatched }
        guard before.window == after.window else { return .switched }
        if let previous = before.viewport, let current = after.viewport, previous != current,
           before.content == after.content { return .shifted }
        guard let old = before.content, let new = after.content else {
            return before.viewport != nil && after.viewport != nil ? .unchanged : .dispatched
        }
        let key = Visit(process: after.process, window: after.window, content: new)
        visits[key, default: 0] += 1
        if visits[key, default: 0] >= 3 { return .circling }
        return old == new ? .unchanged : .changed
    }
}

/// Keep pending writes separate from clicks. A field may be clicked again
/// while the model is checking an earlier submission. Only store per-turn hashes.
struct CuetInputLedger {
    enum Action: Equatable {
        case write(Int)
        case scroll(up: Bool)
        case submit
    }

    struct Entry {
        let action: Action
        let target: DesktopClickLedger.Target
        let before: CuetActionEvidence.Snapshot?
        let sent: Bool

        func covers(_ next: Action, at hit: DesktopClickLedger.Target, frame: CuetActionEvidence.Snapshot?) -> Bool {
            guard action == next, target.process == hit.process, target.started == hit.started,
                  target.window == hit.window else { return false }
            switch action {
            case .write:
                // A field can change its label to the entered value. Geometry
                // takes precedence when moving between AX and keyboard input.
                if let p = target.point, let q = hit.point {
                    return hypot(p.x - q.x, p.y - q.y) <= 12 || target.bounds?.contains(q) == true
                        || hit.bounds?.contains(p) == true
                }
                return target.matches(hit) || hit.point == nil || target.point == nil
            case .scroll:
                guard let p = target.point, let q = hit.point, hypot(p.x - q.x, p.y - q.y) < 36 else { return false }
                return !sent || before == frame
            case .submit:
                return !sent || before == frame
            }
        }
    }

    private var recent: [Entry] = []
    mutating func record(_ entry: Entry) {
        if case .scroll = entry.action { recent.removeAll { if case .scroll = $0.action { true } else { false } } }
        recent.append(entry)
        if recent.count > 12 { recent.removeFirst() }
    }

    func prior(_ action: Action, at target: DesktopClickLedger.Target, frame: CuetActionEvidence.Snapshot?) -> Bool? {
        recent.last { $0.covers(action, at: target, frame: frame) }?.sent
    }
}
