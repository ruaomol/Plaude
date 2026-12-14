import SwiftUI
import PiKit

enum ClawdScreenMotion:String,CaseIterable {
    case opening,watching,focusing,listening,speaking,guiding
    var asset:String { "clawd-screen-\(rawValue).svg" }
}
