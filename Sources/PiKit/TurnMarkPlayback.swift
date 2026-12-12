import Foundation

/// The current reference's 33 ms spark/node sheets and seam handoff, independent of view mounts.
public struct TurnMarkPlayback {
    public enum Mode: Equatable { case spark, nodes, settled }
    public struct Timing: Codable, Equatable {
        public let frameCount: Int
        public let speed: Double
        public init(frameCount: Int, speed: Double) { self.frameCount = frameCount; self.speed = speed }
    }
    public struct Frame: Equatable {
        public let sheet: String
        public let index: Int
    }
    private struct Part { let sheet: String; let from: Int; let to: Int }
    public private(set) var mode: Mode = .spark
    private var began: TimeInterval
    private let timings: [String: Timing]
    private var prefix: [Part] = []
    private let spark = ["thinkingFast", "toolCall1", "thinkingFast", "toolCall2", "thinkingFast", "toolCall3"]
    private let nodes = ["nodes3", "nodes4"]
    public init(timings: [String: Timing], at time: TimeInterval) { self.timings = timings; began = time }
    public mutating func setMode(_ next: Mode, at time: TimeInterval) {
        guard next != mode else { return }
        let previous = frame(at: time)
        prefix = []
        if mode == .spark && next == .nodes, let previous {
            var intro = 0
            switch previous.sheet {
            case "thinkingFast":
                let seam = [0,0,2,3,4,5,6,7,8,9,10,11,12,13,14,14,12,11,10,9,9,7,7,6,6,4,3,2]
                intro = seam[min(previous.index, seam.count - 1)]
            case "toolCall1":
                if previous.index < 58 { prefix.append(.init(sheet: previous.sheet, from: max(48, previous.index), to: 58)); intro = 12 }
                else { let seam = [8,7,6,6,5,4,4,3,2,2,0,0]; intro = seam[min(previous.index - 58, seam.count - 1)] }
            default:
                if let timing = timings[previous.sheet], Double(timing.frameCount - previous.index) * timing.speed <= 600 {
                    prefix.append(.init(sheet: previous.sheet, from: previous.index, to: timing.frameCount))
                }
            }
            if let timing = timings["sparkToNodes"], intro < timing.frameCount { prefix.append(.init(sheet: "sparkToNodes", from: intro, to: timing.frameCount)) }
        }
        mode = next; began = time
    }
    public func frame(at time: TimeInterval) -> Frame? {
        guard mode != .settled else { return nil }
        var elapsed = max(0, (time - began) * 1000)
        for part in prefix {
            guard let timing = timings[part.sheet], timing.speed > 0 else { continue }
            let duration = Double(part.to - part.from) * timing.speed
            if elapsed < duration { return .init(sheet: part.sheet, index: part.from + Int(elapsed / timing.speed)) }
            elapsed -= duration
        }
        let sequence = mode == .spark ? spark : nodes
        let duration = sequence.reduce(0.0) { sum, name in sum + (timings[name].map { Double($0.frameCount) * $0.speed } ?? 0) }
        guard duration > 0 else { return nil }
        elapsed.formTruncatingRemainder(dividingBy: duration)
        for name in sequence {
            guard let timing = timings[name], timing.frameCount > 0, timing.speed > 0 else { continue }
            let duration = Double(timing.frameCount) * timing.speed
            if elapsed < duration { return .init(sheet: name, index: min(timing.frameCount - 1, Int(elapsed / timing.speed))) }
            elapsed -= duration
        }
        return nil
    }
}
