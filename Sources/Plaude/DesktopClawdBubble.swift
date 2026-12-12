import AppKit
import SwiftUI
import PiKit

enum ClawdBubbleKind { case status, reply, reaction, decision, daydream, delivery }

struct ClawdBubbleContent {
    var id: String
    var kind: ClawdBubbleKind
    var text: String
    var icon: ClawdWorkKind = .rest
    var detail = ""
    var choices: [String] = []
    var multiple = false
    var ownAnswer = false
    var session = ""
    var permission: PermissionRequest?
    var question: UserQuestionRequest?
    var dream: ClawdDaydream?
    var deliverables: [LocalArtifact] = []
    var canReply = false
    var replyKey = ""
    var streaming = false
    var cancelling = false
    var primaryAction: ClawdReplyAction { streaming ? .stop : .message }
}

enum ClawdReplyAction { case stop, message }

enum ClawdSurfaceInteraction { case none, composer, menu, artifact }

struct ClawdSurfaceAction: Identifiable {
    let id: String
    let title: String
    let icon: ClawdWorkKind
    var symbol:ClawdMenuSymbol? = nil
    let perform: () -> Void
}

@MainActor final class ClawdBubbleModel: ObservableObject {
    @Published var content: ClawdBubbleContent?
    @Published var visibleText = ""
    @Published var metrics = ClawdSurfaceMetrics()
    @Published var width: CGFloat = 152
    @Published var height: CGFloat = 80
    @Published var tailX: CGFloat = 76
    @Published var tailOnTop = false
    @Published var reduced = false
    @Published var providerSkin: ClawdProviderSkin = .plaude
    @Published var colorScheme: ColorScheme?
    @Published var interaction = ClawdSurfaceInteraction.none
    @Published var conversationSession:String?
    @Published var readingReply = false
    @Published var awaitingReply = false
    @Published var replyHasPages = false
    @Published var poppingThought = false
    @Published var locale=InterfaceLanguage.current
    @Published var actions: [ClawdSurfaceAction] = []
    @Published var menuTitle = "Clawd"
    @Published var artifacts: [LocalArtifact] = []
    @Published var artifactIndex = 0
    @Published var pendingDecision:ClawdBubbleContent?
    @Published var replyArrivalRevision=0
    @Published var surfaceArrival=ClawdSurfaceArrivalEvent()

    var sound:((ClawdSoundCue)->Void)?
    private var lastControlHover = -Double.infinity
    func controlSound(_ cue:ClawdSoundCue) {
        if cue == .tick {
            let now=ProcessInfo.processInfo.systemUptime
            guard now-lastControlHover>=0.10 else { return }
            lastControlHover=now
        }
        sound?(cue)
    }
    var resizeDecision:((Bool)->Void)?
    var stopGeneration:((String)->Void)?
    var composer: AnyView?
    var openDelivery: (([LocalArtifact]) -> Void)?
    var continueDialogue: ((String) -> Void)?
    var cancelWaiting:(() -> Void)?
    var toggleDictation: (() -> Void)?
    var toggleReplyReading: (() -> Void)?
    var popThought:(() -> Void)?
    var voicePermissionPending = false
    var showPendingDecision:(() -> Void)?
    var answer: ((ClawdBubbleContent, Int?, JSON?) -> Void)?
    var openConversation: (() -> Void)?
    var dismiss: (() -> Void)?
}

/// One chrome and one native window for speech, input, decisions and actions.
/// Readable interaction cards share one anchor; thoughts keep a tiny pixel connector.
struct ClawdCompanionBubble: View {
    @ObservedObject var model: ClawdBubbleModel
    private var m: ClawdSurfaceMetrics { model.metrics }
    private var dreaming: Bool { model.interaction == .none && model.content?.dream != nil }
    private var thinking:Bool { model.interaction == .none && model.content?.kind == .status || model.interaction == .composer && model.awaitingReply }
    private var waiting:Bool { model.interaction == .composer && model.awaitingReply }
    private var composing:Bool { model.interaction == .composer && !waiting }
    private var hasTail:Bool { model.interaction != .menu && model.interaction != .artifact }
    private var tail: CGFloat { !hasTail ? 0:dreaming || thinking ? 12:m.tailHeight }
    private var padding: CGFloat { model.interaction == .menu ? 8:dreaming || thinking ? 4*m.scale:m.padding }
    var body: some View {
        ZStack {
            if model.interaction != .none,let composer=model.composer {
                composer.frame(width:m.textWidth)
                    .frame(width:composing ? m.textWidth:0,height:composing ? nil:0,alignment:.top)
                    .opacity(composing ? 1:0).clipped()
                    .allowsHitTesting(composing).accessibilityHidden(!composing)
                    .animation(model.reduced ? nil:.easeInOut(duration:0.16),value:waiting)
            }
            Group {
            switch model.interaction {
            case .composer:
                if waiting {
                    ClawdThinkingIndicator(reduced:model.reduced,skin:model.providerSkin)
                        .frame(width:24*m.scale,height:24*m.scale)
                        .accessibilityAction(named:Text(InterfaceLanguage.text("停止生成",locale:model.locale))) { model.cancelWaiting?() }
                        .transition(.opacity.combined(with:.scale(scale:0.88)))
                }
            case .menu: ClawdBubbleMenu(model: model)
            case .artifact: ClawdArtifactBubble(model:model)
            case .none:
                if let content = model.content {
                    if let dream = content.dream {
                        ClawdDaydreamScene(dream: dream,reduced: model.reduced).id(content.id)
                            .opacity(0.9)
                            .frame(maxWidth: .infinity,maxHeight: .infinity)
                            .contentShape(Rectangle()).onTapGesture { model.popThought?() }
                            .accessibilityAddTraits(.isButton).accessibilityAction { model.popThought?() }
                    } else if content.kind == .delivery {
                        ClawdDeliveryCard(files:content.deliverables,model:model)
                    } else if content.kind == .decision {
                        ClawdDecisionCard(content:content,model:model).id(content.id)
                    } else if content.kind == .status {
                        HStack(spacing:3*m.scale) {
                            if content.icon == .think { ClawdThinkingIndicator(reduced:model.reduced,skin:model.providerSkin).frame(width:24*m.scale,height:24*m.scale) }
                            else { ClawdActivityIcon(kind:content.icon,reduced:model.reduced,skin:model.providerSkin).frame(width:22*m.scale,height:22*m.scale) }
                        }.frame(maxWidth:.infinity,maxHeight:.infinity)
                            .accessibilityElement(children:.contain).accessibilityLabel(content.text.isEmpty ? "正在思考" : content.text)
                    } else {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 6*m.scale) {
                            if content.kind == .reply {
                                ClawdTypewriterLabel(text:content.text,visible:model.visibleText,fontSize:m.font)
                                    .frame(height:max(m.lineHeight*2,ClawdBubblePages.height(content.text,size:m.font,width:m.textWidth)))
                                    .accessibilityLabel(content.text)
                            } else {
                                Text(model.visibleText.isEmpty ? " " : model.visibleText)
                                    .font(ClawdTypography.font(m.font)).lineSpacing(2*m.scale)
                                    .fixedSize(horizontal:false,vertical:true)
                            }
                            if content.kind != .decision, !content.deliverables.isEmpty { ClawdDeliveryCard(files:content.deliverables,model:model) }
                            if content.canReply {
                                HStack(spacing:5*m.scale) {
                                    if content.streaming { ClawdThinkingIndicator(reduced:model.reduced,skin:model.providerSkin).frame(width:12*m.scale,height:12*m.scale).accessibilityLabel("仍在生成回复") }
                                    Spacer(minLength:0)
                                    replyAction(content)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.scrollIndicators(.hidden)
                    }
                }
            }
            }
            .animation(model.reduced ? nil:.easeInOut(duration:0.16),value:waiting)
        }
        // Chrome is measured by the native viewport, independently of the
        // mounted editor. Hidden children cannot stretch a compact thought.
        .frame(width:max(0,model.width-6-padding*2),height:max(0,model.height-6-padding*2-tail))
        .clipped()
        .padding(.horizontal, padding)
        .padding(.top, padding + (model.tailOnTop ? tail : 0))
        .padding(.bottom, padding + (model.tailOnTop ? 0 : tail))
        .foregroundStyle(ClawdChrome.ink)
        .background {
            ZStack {
                ClawdSurface(tailX:model.tailX-3,tailOnTop:model.tailOnTop,showsTail:hasTail,thought:dreaming || thinking,skin:model.providerSkin)
                    .onTapGesture(count:2) { model.toggleReplyReading?() }
            }
        }
        .opacity(model.poppingThought ? 0:1).scaleEffect(model.poppingThought ? 1.05:1)
        .animation(model.reduced ? nil:.easeOut(duration:0.14),value:model.poppingThought)
        .overlay { if model.poppingThought,!model.reduced { ClawdThoughtBurst(skin:model.providerSkin) } }
        .modifier(ClawdSurfaceArrival(event:model.surfaceArrival,reduced:model.reduced,anchor:UnitPoint(x:model.tailX/max(1,model.width),y:model.tailOnTop ? 0:1)))
        .padding(3)
        .frame(width: model.width, height: model.height)
        .environment(\.plaudeReduceMotion, model.reduced)
        .environment(\.clawdControlSound,model.controlSound)
        .environment(\.locale,Locale(identifier:model.locale))
        .preferredColorScheme(model.colorScheme)
    }
    @ViewBuilder private func replyAction(_ content:ClawdBubbleContent)->some View {
        ClawdButton {
            if content.primaryAction == .stop { model.stopGeneration?(content.session) }
            else { model.continueDialogue?(content.session) }
        } label: {
            ClawdSymbol(kind:content.primaryAction == .stop ? .stop:.send)
                .frame(width:13*m.scale,height:13*m.scale).frame(width:25*m.scale,height:21*m.scale)
        }.buttonStyle(ClawdButtonStyle())
            .disabled(content.cancelling)
            .help(content.primaryAction == .stop ? "停止生成":"发送消息")
            .accessibilityLabel(content.primaryAction == .stop ? (content.cancelling ? "正在停止生成":"停止生成"):"发送消息")
    }
}

/// Four quiet flecks suggest a popped soap bubble, without fireworks.
private struct ClawdThoughtBurst:View {
    var skin: ClawdProviderSkin = .plaude
    @ViewState private var expanded=false
    var body:some View {
        Canvas { context,size in
            let points=[CGPoint(x:6,y:9),CGPoint(x:size.width-8,y:10),CGPoint(x:8,y:size.height-17),CGPoint(x:size.width-10,y:size.height-18)]
            let colors=skin.burstColors
            for (index,point) in points.enumerated() {
                context.fill(Path(CGRect(origin:point,size:CGSize(width:2.5,height:2.5))),with:.color(colors[index % colors.count]))
            }
        }.scaleEffect(expanded ? 1.12:0.9).opacity(expanded ? 0:0.82)
            .onAppear { withAnimation(.easeOut(duration:0.18)) { expanded=true } }.allowsHitTesting(false)
    }
}

/// Native menu spacing and section rules, also used by the window's sizing.
@MainActor struct ClawdMenuLayout {
    let model:ClawdBubbleModel
    var width:CGFloat { max(176,min(240,model.metrics.width)) }
    var rowHeight:CGFloat { 28 }
    var headerHeight:CGFloat { model.menuTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || model.menuTitle == "Clawd" ? 0:22 }
    func divider(before index:Int)->Bool {
        guard index>0 else { return false }
        let id=model.actions[index].id
        return id == "settings" || id == "__clawd_open_main__" || model.actions[index-1].id == ClawdConversation.newChatID
    }
    var height:CGFloat { headerHeight+CGFloat(model.actions.count)*rowHeight+CGFloat(model.actions.indices.filter { divider(before:$0) }.count)*9+22 }
}

struct ClawdBubbleMenu:View {
    @ObservedObject var model:ClawdBubbleModel
    @ViewState private var selected:Int?
    @FocusState private var keyboardFocus:Bool
    private var layout:ClawdMenuLayout { .init(model:model) }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            if layout.headerHeight>0 {
                Text(model.menuTitle).font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                    .padding(.horizontal,8).frame(height:layout.headerHeight,alignment:.topLeading)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing:0) {
                        ForEach(Array(model.actions.enumerated()),id:\.element.id) { index,action in
                            if layout.divider(before:index) { Rectangle().fill(Theme.border.opacity(0.6)).frame(height:0.5).padding(.vertical,4) }
                            ClawdButton(sound:nil,action:action.perform) {
                                HStack(spacing:8) {
                                    ClawdMenuIcon(symbol:action.symbol ?? (action.icon == .done ? .check:.chat),selected:selected == index).frame(width:14,height:14)
                                    Text(action.title).font(Theme.sans(12)).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                                }.padding(.horizontal,8).frame(height:layout.rowHeight).contentShape(Rectangle())
                            }.buttonStyle(ReferenceButtonStyle(expanded:selected == index,radius:7))
                                .modifier(ClawdHoverFeedback())
                                .foregroundStyle(Theme.text).onHover { if $0 { selected=index } }
                                .accessibilityIdentifier("clawd.menu."+action.id).id(index)
                        }
                    }
                }.scrollIndicators(.hidden)
                    .onChange(of:selected) { _,index in if let index { proxy.scrollTo(index) } }
            }
        }.animation(model.reduced ? nil:AppMotion.hover,value:selected)
            .onChange(of:model.actions.map(\.id)) { _,_ in if let selected,selected>=model.actions.count { self.selected=nil } }
            .onHover { if !$0 { selected=nil } }
            .focusable().focused($keyboardFocus).focusEffectDisabled().onAppear { keyboardFocus=true }
            .onExitCommand { model.dismiss?() }
            .onKeyPress { press in
                guard !model.actions.isEmpty else { return .ignored }
                if press.key == .downArrow { model.controlSound(.tick);selected=selected.map { ($0+1)%model.actions.count } ?? 0;return .handled }
                if press.key == .upArrow { model.controlSound(.tick);selected=selected.map { ($0+model.actions.count-1)%model.actions.count } ?? model.actions.count-1;return .handled }
                if (press.key == .return || press.characters == " "),let selected { model.actions[selected].perform();return .handled }
                return .ignored
            }
    }
}

/// Smooth CDS corners and a small, softly joined attachment to the character.
/// Thought connectors retain two tiny squares as the only pixel accent.
struct ClawdBubbleShape:Shape {
    var tailX:CGFloat
    var tailOnTop=false
    var showsTail=true
    var corner:CGFloat=12
    var thoughtAmount:CGFloat=0
    init(tailX:CGFloat,tailOnTop:Bool=false,showsTail:Bool=true,corner:CGFloat=12,thought:Bool=false) {
        self.tailX=tailX;self.tailOnTop=tailOnTop;self.showsTail=showsTail;self.corner=corner;thoughtAmount=thought ? 1:0
    }
    var animatableData:AnimatablePair<CGFloat,CGFloat> {
        get { .init(tailX,thoughtAmount) }
        set { tailX=newValue.first;thoughtAmount=newValue.second }
    }
    func path(in rect:CGRect)->Path {
        let r=rect.insetBy(dx:0.75,dy:0.75)
        let thought=min(1,max(0,thoughtAmount)),speech=1-thought
        let tail:CGFloat=showsTail ? 8+4*thought:0
        let body=CGRect(x:r.minX,y:r.minY+(tailOnTop ? tail:0),width:r.width,height:max(0,r.height-tail))
        let radius=min(showsTail ? max(10,corner):max(6,corner),min(body.width,body.height)/2)
        let x=min(body.maxX-14,max(body.minX+14,tailX))
        var p=Path()
        p.move(to:CGPoint(x:body.minX+radius,y:body.minY))
        if showsTail,tailOnTop {
            p.addLine(to:CGPoint(x:x-6*speech,y:body.minY))
            p.addQuadCurve(to:CGPoint(x:x,y:body.minY-7*speech),control:CGPoint(x:x-3*speech,y:body.minY-1.5*speech))
            p.addQuadCurve(to:CGPoint(x:x+6*speech,y:body.minY),control:CGPoint(x:x+3*speech,y:body.minY-1.5*speech))
        }
        p.addLine(to:CGPoint(x:body.maxX-radius,y:body.minY))
        p.addQuadCurve(to:CGPoint(x:body.maxX,y:body.minY+radius),control:CGPoint(x:body.maxX,y:body.minY))
        p.addLine(to:CGPoint(x:body.maxX,y:body.maxY-radius))
        p.addQuadCurve(to:CGPoint(x:body.maxX-radius,y:body.maxY),control:CGPoint(x:body.maxX,y:body.maxY))
        if showsTail,!tailOnTop {
            p.addLine(to:CGPoint(x:x+6*speech,y:body.maxY))
            p.addQuadCurve(to:CGPoint(x:x,y:body.maxY+7*speech),control:CGPoint(x:x+3*speech,y:body.maxY+1.5*speech))
            p.addQuadCurve(to:CGPoint(x:x-6*speech,y:body.maxY),control:CGPoint(x:x-3*speech,y:body.maxY+1.5*speech))
        }
        p.addLine(to:CGPoint(x:body.minX+radius,y:body.maxY))
        p.addQuadCurve(to:CGPoint(x:body.minX,y:body.maxY-radius),control:CGPoint(x:body.minX,y:body.maxY))
        p.addLine(to:CGPoint(x:body.minX,y:body.minY+radius))
        p.addQuadCurve(to:CGPoint(x:body.minX+radius,y:body.minY),control:CGPoint(x:body.minX,y:body.minY));p.closeSubpath()
        if showsTail,thought>0 {
            let y=tailOnTop ? body.minY-6:body.maxY+2
            p.addRoundedRect(in:CGRect(x:x-2*thought,y:y,width:4*thought,height:3*thought),cornerSize:CGSize(width:0.7*thought,height:0.7*thought))
            p.addRoundedRect(in:CGRect(x:x+2,y:tailOnTop ? y-4:y+5,width:2*thought,height:2*thought),cornerSize:CGSize(width:0.4*thought,height:0.4*thought))
        }
        return p
    }
}
