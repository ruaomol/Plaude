import Foundation

/// Quiet-time choreography over the bundled artwork, independent of model
/// prompts or tool activity. Each shuffled round visits every routine once.
public enum ClawdIdleRoutine: CaseIterable, Sendable {
    case look, living, coffee, coffeeFlip, music, reading, bubbles, shy, lowBattery, doze, nap, outlaw
    public struct Pose: Equatable, Sendable {
        public let asset: String
        public let duration: TimeInterval
        public init(_ asset: String, _ duration: TimeInterval) { self.asset=asset;self.duration=duration }
    }
    public var poses: [Pose] {
        switch self {
        case .look: [.init("clawd-idle-look.svg",10)]
        case .living: [.init("clawd-idle-living.svg",16)]
        case .coffee: [.init("clawd-coffee-hand.svg",8.8)]
        case .coffeeFlip: [.init("clawd-coffee-head-flip.svg",8)]
        case .music: [.init("clawd-headphones-groove.svg",8)]
        case .reading: [.init("clawd-idle-reading.svg",14)]
        case .bubbles: [.init("clawd-idle-bubble.svg",13.5)]
        case .shy: [.init("clawd-aegyo-shy.svg",6.4)]
        case .lowBattery: [.init("clawd-idle-low-battery.svg",8)]
        case .doze: [.init("clawd-idle-doze.svg",8),.init("clawd-wake.svg",1.5)]
        case .nap: [.init("clawd-idle-yawn.svg",3.8),.init("clawd-idle-collapse.svg",0.8),.init("clawd-sleeping.svg",6.4),.init("clawd-wake.svg",1.5)]
        case .outlaw: [.init("clawd-outlaw-bender.svg",15),.init("clawd-wake.svg",1.5)]
        }
    }
    public var dream: ClawdDaydream? {
        switch self {
        case .look: .treasure
        case .living: .cookie
        case .coffee, .coffeeFlip: .coffee
        case .music: .music
        case .reading: .book
        case .bubbles: .bubbles
        case .doze, .nap: .moon
        default: nil
        }
    }
    // These drawings stay bundled for source fidelity, but never enter the
    // companion's idle rotation: heart eyes and the letter's sunglasses hero.
    public static let excludedAssets: Set<String> = ["clawd-heart-eyes.svg","clawd-about-hero.svg"]
    public static let assets = Set(allCases.flatMap { $0.poses.map(\.asset) })
}

public struct ClawdIdleRotation {
    private var remaining: [ClawdIdleRoutine] = []
    private var previous: ClawdIdleRoutine?
    public init() {}
    public mutating func next() -> ClawdIdleRoutine {
        if remaining.isEmpty {
            remaining=ClawdIdleRoutine.allCases.shuffled()
            if remaining.first == previous { remaining.swapAt(0,1) }
        }
        let routine=remaining.removeFirst();previous=routine;return routine
    }
}
