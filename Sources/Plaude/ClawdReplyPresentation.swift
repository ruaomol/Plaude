import AppKit
import SwiftUI
import PiKit

/// One laid-out text container. Revealing ink does not rewrap words or rebuild
/// the text view; unrevealed glyphs keep their final positions in the page.
struct ClawdTypewriterLabel:NSViewRepresentable {
    let text:String
    let visible:String
    let fontSize:CGFloat
    var doubleClick:(() -> Void)? = nil
    var navigation:ClawdPageNavigation? = nil
    func makeNSView(context:Context)->ClawdReplyTextView {
        let view=ClawdReplyTextView()
        view.isEditable=false;view.isSelectable=false;view.drawsBackground=false
        view.textContainerInset = .zero;view.textContainer?.lineFragmentPadding=0
        view.isHorizontallyResizable=false;view.isVerticallyResizable=true
        view.textContainer?.widthTracksTextView=true;return view
    }
    func updateNSView(_ view:ClawdReplyTextView,context:Context) {
        view.doubleClick=doubleClick;view.navigation=navigation;view.isSelectable=navigation != nil
        view.show(text:text,visible:visible,size:fontSize)
    }
}

final class ClawdReplyTextView:NSTextView {
    var doubleClick:(() -> Void)?
    var navigation:ClawdPageNavigation?
    override func keyDown(with event:NSEvent) {
        if let navigation,event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty {
            switch event.keyCode {
            case 123:navigation.previous();return
            case 124:navigation.next();return
            case 36,76,53:navigation.returnToInput();return
            default:break
            }
        }
        super.keyDown(with:event)
    }
    override func draw(_ rect:NSRect) {
        super.draw(rect)
    }
    override func mouseDown(with event:NSEvent) {
        if event.clickCount == 2,let doubleClick { doubleClick();return }
        super.mouseDown(with:event)
    }
    private var page=""
    private var pointSize:CGFloat=0
    private var revealed=0
    func show(text:String,visible:String,size:CGFloat) {
        guard let storage=textStorage else { return }
        let ink=NSColor(ClawdChrome.ink)
        if page != text || pointSize != size {
            page=text;pointSize=size;revealed=0
            let paragraph=NSMutableParagraphStyle();paragraph.lineSpacing=2*size/11.5
            storage.setAttributedString(NSAttributedString(string:text,attributes:[.font:ClawdTypography.nsFont(size),.foregroundColor:NSColor.clear,.paragraphStyle:paragraph]))
        }
        let count=min(storage.length,visible.utf16.count)
        if count != revealed {
            if count<revealed { storage.addAttribute(.foregroundColor,value:NSColor.clear,range:NSRange(location:count,length:revealed-count)) }
            if count>revealed { storage.addAttribute(.foregroundColor,value:ink,range:NSRange(location:revealed,length:count-revealed)) }
            revealed=count
        }
    }
}

/// A real native button keeps the same identity when next-page becomes return.
/// The second press of a double-click always exits, even on an unfinished book.
struct ClawdReplyArrow:View {
    var kind:ClawdSymbol.Kind
    var size:CGFloat
    var label:String
    var allowsSingle=true
    var action:() -> Void
    var returnToInput:() -> Void
    @Environment(\.clawdControlSound) private var sound
    var body:some View {
        ClawdReplyArrowNative(label:label,allowsSingle:allowsSingle,action:action,returnToInput:returnToInput,sound:sound)
            .overlay {
                ClawdSymbol(kind:kind).frame(width:size,height:size)
                    .foregroundStyle(ClawdChrome.ink.opacity(allowsSingle ? 1:0.38)).allowsHitTesting(false)
            }
            .modifier(ReferenceControlFeedback(pressed:false))
            .modifier(ClawdHoverFeedback())
    }
}
private struct ClawdReplyArrowNative:NSViewRepresentable {
    let label:String
    let allowsSingle:Bool
    let action:()->Void
    let returnToInput:()->Void
    let sound:((ClawdSoundCue)->Void)?
    func makeNSView(context:Context)->ClawdReplyArrowButton {
        let button=ClawdReplyArrowButton();button.isBordered=false;button.title=""
        button.imagePosition = .imageOnly;button.focusRingType = .none
        button.target=button;button.action=#selector(ClawdReplyArrowButton.activate)
        return button
    }
    func updateNSView(_ button:ClawdReplyArrowButton,context:Context) {
        button.allowsSingle=allowsSingle
        button.single=action;button.returnToInput=returnToInput;button.feedbackSound=sound
        button.setAccessibilityLabel(label);button.toolTip=label
    }
}
final class ClawdReplyArrowButton:NSButton {
    var allowsSingle=true
    var single:(() -> Void)?
    var returnToInput:(() -> Void)?
    var feedbackSound:((ClawdSoundCue)->Void)?
    @objc func activate() { if allowsSingle { feedbackSound?(.select);single?() } }
    override func mouseDown(with event:NSEvent) {
        if event.clickCount>=2 { feedbackSound?(.select);returnToInput?();return }
        super.mouseDown(with:event)
    }
}
struct ClawdPageNavigation {
    var previous:() -> Void
    var next:() -> Void
    var returnToInput:() -> Void
}

/// Reuse the original full-resolution Claude spark sheets without rasterization.
@MainActor enum ClawdSparkAssets {
    private static let playback=TurnMarkPlayback(timings:OfficialSparkCache.timings,at:0)
    static func frame(at time:Double,reduced:Bool)->CGImage? {
        if reduced { return OfficialSparkCache.idle?.cgImage(forProposedRect:nil,context:nil,hints:nil) }
        return playback.frame(at:time).flatMap { OfficialSparkCache.frame($0) }
    }
}

struct ClawdThinkingIndicator:View {
    var reduced=false
    var active=true
    var skin: ClawdProviderSkin = .plaude
    var body:some View {
        Group {
            if skin == .plaude {
                TimelineView(.animation(minimumInterval:1/30,paused:reduced || !active)) { timeline in
                    if let image=ClawdSparkAssets.frame(at:timeline.date.timeIntervalSinceReferenceDate,reduced:reduced) {
                        Image(decorative:image,scale:1).resizable().interpolation(.high).scaledToFit()
                    }
                }
            } else {
                GeometryReader { geo in
                    let side = max(10, min(geo.size.width, geo.size.height))
                    ProviderLoadingView(
                        kind: skin.providerMarkKind,
                        active: active,
                        label: "思考中",
                        size: side,
                        delay: 0
                    )
                    .environment(\.plaudeReduceMotion, reduced)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }.accessibilityLabel("思考中")
    }
}
