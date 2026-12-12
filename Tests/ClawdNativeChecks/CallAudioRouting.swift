import Foundation
import CoreAudio
@testable import Plaude

@main struct CallAudioRoutingChecks {
    static func main() throws {
        let bt = kAudioDeviceTransportTypeBluetooth
        let headset = CallAudioRoute(input: .init(transport:bt,uid:"headset-1:input"), output:.init(transport:bt,uid:"headset-1:output"))
        precondition(headset.usesBluetoothHeadset)
        precondition(!headset.allowsVoiceProcessing)
        precondition(!CallAudioRoute(input:.init(transport:0,uid:"microphone"),output:.init(transport:bt,uid:"headset-1:output")).usesBluetoothHeadset)
        precondition(!CallAudioRoute(input:.init(transport:bt,uid:"headset-1:input"),output:.init(transport:bt,uid:"speaker-2:output")).usesBluetoothHeadset)
        precondition(!CallAudioRoute(input:.init(transport:bt,uid:""),output:.init(transport:bt,uid:"")).usesBluetoothHeadset)
        let usb = kAudioDeviceTransportTypeUSB
        let builtIn = kAudioDeviceTransportTypeBuiltIn
        let split = CallAudioRoute(input:.init(id:3,transport:bt,uid:"headset-1:input"),output:.init(id:4,transport:usb,uid:"edifier"))
        precondition(split.usesSplitDevices && !split.allowsVoiceProcessing,"A Bluetooth microphone plus speakers must not enable voice processing")
        precondition(!CallAudioRoute(input:.init(transport:usb,uid:"mic-a"),output:.init(transport:usb,uid:"speaker-b")).allowsVoiceProcessing)
        let mac = CallAudioRoute(input:.init(id:1,transport:builtIn,uid:"BuiltInMicrophoneDevice"),output:.init(id:2,transport:builtIn,uid:"BuiltInSpeakerDevice"))
        precondition(mac.usesSplitDevices && mac.allowsVoiceProcessing,"The built-in pair keeps echo cancellation")
        precondition(CallAudioRoute(input:.init(transport:usb,uid:"iface:input"),output:.init(transport:usb,uid:"iface:output")).allowsVoiceProcessing)
        let current = CallAudioRoute.current
        let report: [String: Any] = ["passed":true,"splitRouteKeepsSelectedMicrophone":true,"builtInPairKeepsEchoCancellation":true,"sameDeviceKeepsEchoCancellation":true,"currentSplitRoute":current.usesSplitDevices,"currentAllowsVoiceProcessing":current.allowsVoiceProcessing,"audioEngineStarted":false,"microphoneOpened":false,"systemDevicesChanged":false]
        let data = try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:URL(fileURLWithPath:"Artifacts/dictation-repair-20261023/audio-routing.json"))
        print(String(decoding:data,as:UTF8.self))
    }
}
