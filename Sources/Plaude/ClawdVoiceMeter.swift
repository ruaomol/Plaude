import SwiftUI

/// The same waterline as the call, driven by the existing native microphone.
struct ClawdVoiceMeter:View {
    let level:Float
    let phase:VoiceInput.Phase
    var reduced=false
    var body:some View {
        ClawdCallWaterline(state:phase == .listening ? .receiving:.transcribing,level:level,reduced:reduced)
            .accessibilityLabel(InterfaceLanguage.text(phase == .listening ? "正在接收语音":"正在处理语音"))
            .accessibilityValue("\(Int(min(1,max(0,level.isFinite ? level*18:0))*100))%")
    }
}
