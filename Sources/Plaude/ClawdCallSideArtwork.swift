import SwiftUI

/// Real activity selects an independently drawn upright, edge-specific rig.
/// Emotions continue to come from this same call's existing face projection.
enum ClawdCallSideArtwork {
    struct Presentation {
        let url: URL
        let viewport: String
        let pose: String?
    }

    static func presentation(character: CompanionCallCharacter?, sharing: Bool, edge: ClawdCallIslandPlacement.Edge,
                             activity: ClawdCallActivityState, motion: ClawdScreenMotion) -> Presentation {
        let name = sharing ? asset(edge: edge) : activity.asset
        guard let character else {
            return Presentation(url: ClawdAssets.directory.appendingPathComponent(name),
                                viewport: sharing ? "-3 1 21 18" : "-2 1 21 18", pose: sharing ? motion.rawValue : nil)
        }
        // At 44pt the costume's quarter-unit grid lands on whole Retina
        // pixels. Square cameras also avoid a fractional letterbox offset.
        if sharing {
            return Presentation(url: character.artwork(name), viewport: "-3.5 -1 22 22", pose: motion.rawValue)
        }
        return Presentation(url: character.artwork("clawd-side-phone.svg"), viewport: "-2.5 -1 22 22", pose: activity.artworkState)
    }

    static func state(activity:ClawdCallActivityState,speaking:Bool,background:Bool,opening:Bool=false)->ClawdScreenMotion {
        if opening { return .opening }
        if speaking { return .speaking }
        switch activity {
        case .dialing:return .opening
        case .receiving:return .listening
        case .thinking,.transcribing,.typing,.awaitingInput:return .focusing
        case .working:return .guiding
        default:return background ? .guiding:.watching
        }
    }
    static func asset(edge:ClawdCallIslandPlacement.Edge)->String {
        "clawd-side-\(edge == .right ? "right":"left").svg"
    }
}
