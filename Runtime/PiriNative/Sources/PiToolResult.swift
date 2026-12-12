import Foundation
struct PiToolResult: Sendable {
    enum DesktopFrameChange: String, Sendable {
        case unchanged, replaced, invalidated
    }

    var text: String
    var image: Data? = nil
    var imageMIME: String = "image/jpeg"
    var ok = true
    var replyCard: PiriReplyCard? = nil
    var desktopFrameChange: DesktopFrameChange = .unchanged
    var musicDestinationChange: PiriMusicRouting.DestinationChange? = nil
    var completedTurnReply: String? = nil
    var desktopWindow: PiriDesktopWindow? = nil
    var desktopPlayback: PiriDesktopPlayback? = nil
    var desktopInputNeedsReview = false

    var modelText: String {
        desktopFrameChange == .invalidated ? "【当前窗口画面已失效】\n" + text : text
    }
}

