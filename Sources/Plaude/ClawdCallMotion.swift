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
