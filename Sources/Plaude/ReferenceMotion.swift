import SwiftUI

// Original CDS message-fade-up samples and easing, rendered with the native animation clock.
enum ReferenceMotion {
    static let message: [Double] = [0, 0.0049, 0.019, 0.0412, 0.0706, 0.1061, 0.1469, 0.1921, 0.2407, 0.292, 0.3452, 0.3997, 0.4547, 0.5097, 0.5642, 0.6177, 0.6698, 0.72, 0.7681, 0.8139, 0.8571, 0.8975, 0.935, 0.9696, 1.0011, 1.0296, 1.055, 1.0775, 1.0971, 1.1139, 1.1279, 1.1394, 1.1484, 1.1551, 1.1597, 1.1623, 1.163, 1.1621, 1.1598, 1.1561, 1.1512, 1.1454, 1.1387, 1.1313, 1.1234, 1.115, 1.1063, 1.0974, 1.0884, 1.0794, 1.0706, 1.0619, 1.0534, 1.0452, 1.0374, 1.03, 1.0229, 1.0164, 1.0103, 1.0047, 0.9996, 0.9949, 0.9908, 0.9872, 0.984, 0.9813, 0.979, 0.9772, 0.9757, 0.9747, 0.9739, 0.9735, 0.9734, 0.9736, 0.974, 0.9746, 0.9754, 0.9764, 0.9774, 0.9787, 0.98, 0.9813, 0.9827, 0.9842, 0.9857, 0.9871, 0.9886, 0.99, 0.9914, 0.9927, 0.994, 0.9952, 0.9963, 0.9974, 0.9984, 0.9993, 1.0001, 1.0009, 1.0015, 1.0021, 1.0026, 1.0031, 1.0034, 1.0037, 1.004, 1.0041, 1.0043, 1, 1, 1]
    static func messageProgress(_ fraction: Double) -> Double {
        let index = min(Double(message.count - 1), max(0, fraction) * Double(message.count - 1))
        let lower = Int(index), upper = min(message.count - 1, lower + 1)
        return message[lower] + (message[upper] - message[lower]) * (index - Double(lower))
    }
    static func shimmer(_ time: Double) -> Double {
        let x = min(1, max(0, (time - 0.15) / 0.7))
        func cubic(_ t: Double, _ a: Double, _ b: Double) -> Double { 3 * (1-t) * (1-t) * t * a + 3 * (1-t) * t * t * b + t * t * t }
        var low = 0.0, high = 1.0
        for _ in 0..<14 { let mid = (low + high) / 2; if cubic(mid, 0.714, 0.211) < x { low = mid } else { high = mid } }
        return cubic((low + high) / 2, 0.121, 0.888)
    }
}
struct MessageEntrance: ViewModifier {
    let enabled: Bool
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewState private var started = Date()
    @ViewState private var completed = false
    @ViewState private var animateOnMount: Bool?
    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: completed || !(animateOnMount ?? enabled) || reduceMotion)) { context in
            let progress = completed || !(animateOnMount ?? enabled) || reduceMotion ? 1 : ReferenceMotion.messageProgress(context.date.timeIntervalSince(started) / 1.1)
            content.opacity(min(1, max(0, progress))).offset(y: 10 * (1 - progress))
                .transaction { $0.animation = nil }
        }.task {
            animateOnMount = enabled
            guard enabled && !reduceMotion else { completed = true; return }
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            if !Task.isCancelled { completed = true }
        }
    }
}
