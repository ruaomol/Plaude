import Foundation
import PiKit
@testable import Plaude

/// Exercise the real worker's serialized UTF-8 replies, including a command
/// larger than a pipe read and a subsequent small response on the same process.
@main struct CallPolicyTransportChecks {
    static func main() async throws {
        let policy = EidolonPolicy()
        defer { policy.stop() }
        let small = "我接着说。"
        let large = String(repeating: "中日英 mixed 🦀 ", count: 1200) + "完。"
        var samples: [Double] = []
        _ = try await policy.request("reset")
        for index in 0..<120 {
            let text = index.isMultiple(of: 10) ? large : small
            let start = ProcessInfo.processInfo.systemUptime
            let reply = try await policy.request("user_said", args: [.string(text)])
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            precondition(reply["commands"].array.count == 1)
            let command = reply["commands"].array[0]
            precondition(command["type"].string == "QueueTurn")
            precondition(command["text"].string == text, "Lost text at a pipe or UTF-8 boundary")
            let empty = try await policy.request("user_heard")
            precondition(empty["commands"].array.isEmpty, "Read from the previous policy response")
            if !index.isMultiple(of: 10) { samples.append(elapsed) }
        }
        let sorted = samples.sorted()
        let result: [String: Any] = [
            "passed": true, "shortSamples": sorted.count, "longResponses": 12,
            "medianShortMS": sorted[sorted.count / 2], "p95ShortMS": sorted[sorted.count * 95 / 100]
        ]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}
