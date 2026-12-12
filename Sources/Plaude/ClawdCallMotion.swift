import SwiftUI

enum ClawdCallActivityState:String,CaseIterable {
    case dialing,listening,receiving,transcribing,thinking,working,typing,speaking,muted,ended,taskCompleted,awaitingInput
    var artworkState: String {
        switch self {
        case .muted, .awaitingInput: "listening"
        case .taskCompleted: "task-completed"
        default: rawValue
        }
    }
    var asset: String { "clawd-call-\(artworkState).svg" }
}

/// Bounded history of actual PCM RMS values. Silence is a flat line, not an
/// endless simulated wave. Fast attack and slower release keep quiet input legible.
struct ClawdCallEnvelope {
    private(set) var samples=Array(repeating:0.0,count:48)
    mutating func append(_ level:Float) {
        let value=level.isFinite ? min(1,sqrt(max(0,Double(level)-0.003)*14)):0
        let previous=samples.last ?? 0
        samples.removeFirst();samples.append(previous+(value-previous)*(value>previous ? 0.72:0.28))
    }
    func value(at x:Double)->Double {
        let position=min(Double(samples.count-1),max(0,x*Double(samples.count-1)))
        let low=Int(position),high=min(samples.count-1,low+1)
        return samples[low]+(samples[high]-samples[low])*(position-Double(low))
    }
}

enum ClawdCallWaveStyle:Int,CaseIterable {
    case broad,paired,ripple,tide,fine
    func value(_ x:Double,_ time:Double)->Double {
        switch self {
        case .broad:return sin(x * .pi*3-time*1.8)*0.82+sin(x * .pi*6-time*1.1)*0.18
        case .paired:return sin(x * .pi*4+time*1.7)*0.7+sin(x * .pi*7-time*1.2)*0.3
        case .ripple:return sin(x * .pi*5-time*2.2)*0.72+sin(x * .pi*8-time*1.4)*0.28
        case .tide:return sin(x * .pi*2.5-time*1.45)*0.86+sin(x * .pi*5+time)*0.14
        case .fine:return sin(x * .pi*6-time*1.9)*0.72+sin(x * .pi*3+time*0.8)*0.28
        }
    }
}

struct ClawdCallWaveSelection {
    private(set) var selected=ClawdCallWaveStyle.ripple
    private var from=ClawdCallWaveStyle.allCases.map { $0 == .ripple ? 1.0:0 }
    private var changedAt = -Double.infinity
    func weights(at time:Double)->[Double] {
        let p=min(1,max(0,(time-changedAt)/0.48)),mix=p*p*(3-2*p)
        return ClawdCallWaveStyle.allCases.enumerated().map { index,style in from[index]*(1-mix)+(style == selected ? mix:0) }
    }
    mutating func choose(_ style:ClawdCallWaveStyle,at time:Double) {
        from=weights(at:time);selected=style;changedAt=time
    }
    mutating func vary(at time:Double) {
        if let style=ClawdCallWaveStyle.allCases.filter({$0 != selected}).randomElement() { choose(style,at:time) }
    }
}

struct ClawdCallWaterline:View {
    let state:ClawdCallActivityState
    let level:Float
    let reduced:Bool
    var active=true
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    @ViewState private var envelope=ClawdCallEnvelope()
    @ViewState private var currentLevel:Float=0
    @ViewState private var selection=ClawdCallWaveSelection()
    var body:some View {
        TimelineView(.animation(minimumInterval:1/30,paused:!active || reduced || state == .ended || state == .muted)) { timeline in
            Canvas { context,size in
                let time=reduced ? 0:timeline.date.timeIntervalSinceReferenceDate
                let color=state == .speaking ? skinState.active.bubbleAccent : Theme.secondary
                if state == .thinking || state == .working || state == .typing || state == .transcribing {
                    for index in 0..<3 {
                        let phase=time*3-Double(index)*0.65
                        let lift=reduced ? 0:sin(phase)*1.4
                        let alpha=reduced ? 0.55:0.3+0.28*(sin(phase)+1)/2
                        let rect=CGRect(x:size.width/2+CGFloat(index-1)*7-1,y:size.height/2-1+lift,width:2,height:2)
                        context.fill(Path(roundedRect:rect,cornerRadius:0.5),with:.color(color.opacity(alpha)))
                    }
                } else {
                    let weights=selection.weights(at:reduced ? .infinity:timeline.date.timeIntervalSinceReferenceDate)
                    var path=Path()
                    for step in 0...144 {
                        let x=Double(step)/144
                        let energy=envelope.value(at:x)
                        let edge=pow(sin(.pi*x),1.2)
                        let ripple=ClawdCallWaveStyle.allCases.enumerated().reduce(0.0) { sum,item in
                            weights[item.offset]>0.0001 ? sum+weights[item.offset]*item.element.value(x,time):sum
                        }
                        let y=Double(size.height)/2+ripple*energy*min(11,Double(size.height)*0.36)*edge
                        let point=CGPoint(x:x*size.width,y:y)
                        if step==0 { path.move(to:point) } else { path.addLine(to:point) }
                    }
                    context.stroke(path,with:.color(color.opacity(state == .muted || state == .ended ? 0.15:0.58)),style:StrokeStyle(lineWidth:1.15,lineCap:.round,lineJoin:.round))
                }
            }
        }.onAppear { currentLevel=level;envelope.append(level);selection.vary(at:Date.timeIntervalSinceReferenceDate) }
            .onChange(of:active) { _,value in if value { envelope=ClawdCallEnvelope();envelope.append(level);selection.vary(at:Date.timeIntervalSinceReferenceDate) } }
            .onChange(of:state) { old,value in if active,value == .receiving,old != value { selection.vary(at:Date.timeIntervalSinceReferenceDate) } }
            .onChange(of:level) { _,value in currentLevel=value;if reduced,active { envelope.append(value) } }
            .task(id:"\(active)|\(reduced)|\(state == .ended || state == .muted)") {
                guard active,!reduced,state != .ended,state != .muted else { return }
                while !Task.isCancelled {
                    envelope.append(currentLevel)
                    do { try await Task.sleep(for:.milliseconds(33)) } catch { return }
                }
            }
            .accessibilityHidden(true)
    }
}

/// One current text owner. Retired glyphs are removed synchronously; only the
/// incoming surface animates, so role changes never crossfade two text layers.
struct ClawdCallMessageArrival:ViewModifier {
    let identity:String
    let reduced:Bool
    var enabled=true
    @ViewState private var phase=0.0
    func body(content:Content)->some View {
        content.opacity(reduced || !enabled ? 1:0.9+0.1*phase).offset(y:reduced || !enabled ? 0:1-phase)
            .task(id:identity) {
                guard !reduced,enabled else { phase=1;return }
                var transaction=Transaction();transaction.disablesAnimations=true
                withTransaction(transaction) { phase=0 }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration:0.16)) { phase=1 }
            }
    }
}

@MainActor struct ClawdCallInkSurface:View {
    let content:ClawdCallPresentation.Content
    let activity:ClawdCallActivityState
    let level:Float
    let reduced:Bool
    var messageID:UInt64=0
    private var text:String {
        switch content { case .recognizing(let s),.recognized(let s),.reply(let s):s;default:"" }
    }
    private var input:Bool { switch content { case .recognizing,.recognized:true;default:false } }
    private var identity:String { "\(messageID):\(input ? "input":"reply")" }
    var body:some View {
        ZStack {
            ClawdCallWaterline(state:activity,level:level,reduced:reduced,active:text.isEmpty)
                .frame(width:160,height:36).frame(maxWidth:.infinity,maxHeight:.infinity)
                .opacity(text.isEmpty ? 1:0).animation(reduced ? nil:.easeOut(duration:0.16),value:text.isEmpty)
            if !text.isEmpty {
                Group {
                    if input {
                        ClawdIslandRollingCaption(
                            text: text,
                            font: Theme.sans(13),
                            nsFont: Theme.nsSans(13),
                            color: Theme.secondary,
                            lineSpacing: 1,
                            maxLines: 2,
                            alignment: .leading,
                            reduced: reduced
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        .accessibilityElement(children: .ignore).accessibilityLabel(text)
                        .accessibilityIdentifier("clawd.call.transcript")
                    } else {
                        ClawdCallCaption(text:text,streaming:true,reduced:reduced,messageID:messageID)
                            .transaction { $0.animation=nil;$0.disablesAnimations=true }
                    }
                }.transition(.identity)
                    .modifier(ClawdCallMessageArrival(identity:identity,reduced:reduced))
                    .id(identity).transition(.identity)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

struct ClawdCallTextRevision:Equatable {
    let stable:String
    let changed:String
    init(previous:String,current:String) {
        stable=String(zip(previous,current).prefix { $0 == $1 }.map(\.0))
        changed=String(current.dropFirst(stable.count))
    }
}

/// Keep settled text still. Only the newly received tail fades into its place.
struct ClawdCallLiveText:View {
    let text:String
    let font:Font
    let color:Color
    let reduced:Bool
    @ViewState private var prefix=""
    @ViewState private var revealed=true
    var body:some View {
        let revision=ClawdCallTextRevision(previous:prefix,current:text)
        (Text(revision.stable).foregroundColor(color)+Text(revision.changed).foregroundColor(color.opacity(revealed || reduced ? 1:0.86)))
            .font(font)
            .onChange(of:text) { old,_ in prefix=old }
            .task(id:text) {
                guard !reduced else { return }
                revealed=false
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration:0.12)) { revealed=true }
            }
    }
}

/// Reuse the companion's lossless, lazy native-font pagination. Only one page
/// is mounted; page changes replace its glyphs before animating incoming ink.
@MainActor struct ClawdCallCaption:View {
    let text:String
    let streaming:Bool
    let reduced:Bool
    var messageID:UInt64=0
    @StateObject private var pages=ClawdReplyPages()
    @ViewState private var shownAt=Date.now
    var body:some View {
        GeometryReader { geometry in
            let width=max(80,geometry.size.width)
            let height=max(36,min(118,geometry.size.height))
            Group {
                if streaming { ClawdCallLiveText(text:pages.text,font:Theme.sans(13),color:Theme.text,reduced:reduced) }
                else { Text(pages.text).font(Theme.sans(13)).foregroundStyle(Theme.text) }
            }.lineSpacing(1).multilineTextAlignment(.leading)
                .frame(maxWidth:.infinity,alignment:.leading).frame(height:height)
                .transaction { $0.animation=nil;$0.disablesAnimations=true }
                .modifier(ClawdCallMessageArrival(identity:"\(messageID):page:\(pages.index)",reduced:reduced,enabled:pages.index>0))
                .id("\(messageID):page:\(pages.index)").transition(.identity)
                .frame(width:geometry.size.width,height:geometry.size.height)
                .modifier(ClawdTextOverflowFade(edges:.init(top:true,bottom:true),depth:3))
                .accessibilityElement(children:.ignore).accessibilityLabel(pages.text)
                .accessibilityIdentifier("clawd.call.caption")
                .task(id:"\(width)|\(height)|\(text)") {
                    pages.update(text,id:"\(messageID):\(streaming ? "reply":"recognized")",font:13,width:width,height:height,nativeFont:Theme.nsSans(13),lineSpacing:1)
                }
                .task(id:pages.hasNext) {
                    while pages.hasNext,!Task.isCancelled {
                        let interval=max(0.8,ClawdCallPresentation.readingTime(pages.text)-Date.now.timeIntervalSince(shownAt))
                        do { try await Task.sleep(for:.seconds(interval)) } catch { return }
                        guard pages.hasNext,!Task.isCancelled else { return }
                        pages.next();shownAt = .now
                    }
                }
        }
    }
}

private struct ClawdRollingCaptionContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Rolling teleprompter caption for compact surfaces (Dynamic Island, side
/// flyout, and live input transcript). Grows cleanly up to `maxLines`; once
/// longer speech arrives, older lines glide smoothly upward and dissolve at
/// the top edge so newly spoken words are never cut off at the tail.
@MainActor struct ClawdIslandRollingCaption: View {
    let text: String
    let font: Font
    let nsFont: NSFont
    let color: Color
    var lineSpacing: CGFloat = 3
    var maxLines: Int = 3
    var alignment: TextAlignment = .leading
    let reduced: Bool

    @ViewState private var contentHeight: CGFloat = 0
    @ViewState private var scrollOffset: CGFloat = 0

    private var lineHeight: CGFloat {
        let latin = ceil(nsFont.ascender - nsFont.descender + nsFont.leading)
        let cjk = ceil(nsFont.pointSize * 1.44)
        return max(latin, cjk) + lineSpacing
    }

    private var maxViewportHeight: CGFloat {
        ceil(CGFloat(maxLines) * lineHeight)
    }

    private var visibleHeight: CGFloat {
        guard !text.isEmpty else { return lineHeight }
        let measured = contentHeight > 0 ? contentHeight : lineHeight
        return min(maxViewportHeight, max(lineHeight, ceil(measured)))
    }

    private var targetOverflow: CGFloat {
        max(0, contentHeight - maxViewportHeight)
    }

    var body: some View {
        let frameAlignment: Alignment = alignment == .center ? .top : .topLeading
        let overflowing = scrollOffset > 1 || targetOverflow > 1
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: visibleHeight)
            .overlay(alignment: frameAlignment) {
                ClawdCallLiveText(text: text, font: font, color: color, reduced: reduced)
                    .lineSpacing(lineSpacing)
                    .multilineTextAlignment(alignment)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: ClawdRollingCaptionContentHeight.self, value: proxy.size.height)
                        }
                    )
                    .offset(y: -scrollOffset)
            }
            .clipped()
            .modifier(
                ClawdTextOverflowFade(
                    edges: .init(top: overflowing, bottom: false),
                    depth: min(22, lineHeight * 1.15)
                )
            )
            .onPreferenceChange(ClawdRollingCaptionContentHeight.self) { measured in
                guard measured.isFinite, measured > 0 else { return }
                if abs(contentHeight - measured) > 0.5 {
                    contentHeight = measured
                }
            }
            .onChange(of: targetOverflow) { _, next in
                if reduced || next == 0 {
                    scrollOffset = next
                } else {
                    withAnimation(.timingCurve(0.22, 0.75, 0.25, 1, duration: 0.24)) {
                        scrollOffset = next
                    }
                }
            }
    }
}
