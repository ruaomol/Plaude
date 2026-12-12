import Foundation

/// Local personality episodes, independent of agent/tool/task state. Coins are
/// an imagined treasure, never a task reward, balance or progress indicator.
public enum ClawdDaydream: String, CaseIterable, Sendable {
    case treasure, coffee, cookie, music, book, moon, bubbles, stars, breeze
    public var asset: String {
        switch self {
        case .treasure, .stars: "clawd-idle-look.svg"
        case .coffee: "clawd-coffee-hand.svg"
        case .cookie: "clawd-idle-living.svg"
        case .music: "clawd-headphones-groove.svg"
        case .book: "clawd-idle-reading.svg"
        case .moon: "clawd-idle-doze.svg"
        case .bubbles: "clawd-idle-bubble.svg"
        case .breeze: "clawd-idle-follow.svg"
        }
    }
    public var label: String {
        switch self {
        case .treasure: "在幻想闪闪发光的金币"
        case .coffee: "想喝一杯热咖啡"
        case .cookie: "惦记着一块小饼干"
        case .music: "脑袋里响起了小曲子"
        case .book: "想找一本喜欢的书"
        case .moon: "在月亮和星星之间打盹"
        case .bubbles: "在想象飘起来的肥皂泡"
        case .stars: "正在做一个星星的白日梦"
        case .breeze: "想吹一会儿微风"
        }
    }
    /// Optional thought bubbles. Artwork rotation lives in ClawdIdleRoutine;
    /// a pose does not need a matching bubble to be eligible during quiet time.
    public static let idleChoices: [Self] = allCases
    public static func allowed(visible: Bool, phase: DesktopClawdPhase, busy: Bool, interacting: Bool, typing: Bool) -> Bool {
        visible && !busy && !interacting && !typing && (phase == .idle || phase == .yawning || phase == .dozing || phase == .sleeping)
    }
}
