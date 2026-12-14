import CoreGraphics
import Foundation

/// One background watcher bound to one AX window for its lifetime.
@MainActor
final class PiriScreenWatch {
    enum Progress: Equatable { case waiting, verifying }
    enum Outcome {
        case matched
        case timedOut
        case windowChanged
        case stopped
    }

    private var task: Task<Void, Never>?
    private var owner: UUID?

    static func requestedLabel(in request: String) -> String? {
        let input = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...160).contains(input.utf16.count),
              !input.contains(where: \.isNewline),
              input.dropLast().allSatisfy({ !";；。?？!！".contains($0) }) else { return nil }
        let text = input.trimmingCharacters(in: CharacterSet(charactersIn: ".?？。!！").union(.whitespacesAndNewlines))
        let patterns = [
            #"^(?:请)?(?:等到|等|当)[「『“"']?(.+?)[」』”"']?(?:按钮|控件|选项|链接)?(?:出现|显示|可见)(?:之后|以后|时|的时候|后)?[，, ]*(?:就)?(?:提醒我|告诉我|通知我)$"#,
            #"(?i)^(?:please )?(?:notify me|alert me|let me know|tell me) (?:when|once|as soon as) (?:the )?(.+?) (?:appears|is visible|shows up|becomes visible)$"#,
            #"(?i)^(?:please )?wait for (?:the )?(.+?) to (?:appear|be visible|show up)(?: and (?:then )?|, )(?:notify me|alert me|let me know|tell me)$"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let label = String(text[range]).trimmingCharacters(
                in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "「」『』“”\"'")))
            guard (1...70).contains(label.utf16.count),
                  label.range(of: #"(?i)(?:\b(?:and (?:then|click|open|press|send)|then|after|when|today|tomorrow)\b|然后|同时|并且|并(?:点击|打开|发送|提交)|之后|以后|明天|今晚|分钟|小时)"#,
                              options: .regularExpression) == nil,
                  !["他", "她", "它", "这个", "这里", "it", "this", "that", "they", "he", "she"].contains(label.lowercased()) else { return nil }
            return label
        }
        return nil
    }

    func start(probe: CuetWatchProbe, mode: CuetWatchProbe.Mode,
               valid: @escaping @MainActor () -> Bool,
               onProgress: @escaping @MainActor (Progress) -> Void,
               completion: @escaping @MainActor (Outcome) -> Void) {
        clear()
        let owner = UUID()
        self.owner = owner
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3 * 3600))
        task = Task { [weak self] in
            var state = CuetWatchProbe.State(mode: mode)
            var reported: Progress?
            while !Task.isCancelled {
                guard let self, self.owner == owner else { return }
                guard valid() else { self.finish(.stopped, owner: owner, completion: completion); return }
                guard clock.now < deadline else { self.finish(.timedOut, owner: owner, completion: completion); return }
                let sample = await Task.detached(priority: .utility) { probe.read() }.value
                guard self.owner == owner, !Task.isCancelled else { return }
                guard valid() else { self.finish(.stopped, owner: owner, completion: completion); return }
                let progress = state.read(sample)
                switch progress {
                case .lost: self.finish(.windowChanged, owner: owner, completion: completion); return
                case .matched: self.finish(.matched, owner: owner, completion: completion); return
                case .waiting, .verifying:
                    let next: Progress = progress == .verifying ? .verifying : .waiting
                    if reported != next { reported = next; onProgress(next) }
                }
                do { try await clock.sleep(until: min(deadline, clock.now.advanced(by: .seconds(5)))) } catch { return }
            }
        }
    }

    func clear() {
        owner = nil
        task?.cancel()
        task = nil
    }

    private func finish(_ outcome: Outcome, owner: UUID, completion: @MainActor (Outcome) -> Void) {
        guard self.owner == owner, !Task.isCancelled else { return }
        self.owner = nil
        task = nil
        completion(outcome)
    }
}

