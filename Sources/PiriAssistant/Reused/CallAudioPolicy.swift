import AVFAudio
import CoreAudio

/// Read-only route metadata. Never changes the user's default devices or volume.
struct CallAudioRoute {
    struct Endpoint {
        var id: AudioDeviceID = 0
        var transport: UInt32
        var uid: String
        var bluetooth: Bool {
            transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        }
        var identity: String {
            uid.replacingOccurrences(of: "(?i)([:._-]?(input|output))$", with: "", options: .regularExpression)
        }
    }
    let input: Endpoint
    let output: Endpoint
    var sameDevice: Bool {
        if input.id != 0, output.id != 0, input.id == output.id { return true }
        return !input.identity.isEmpty && input.identity == output.identity
    }
    var usesSplitDevices: Bool { !sameDevice }
    var usesBluetoothHeadset: Bool {
        input.bluetooth && output.bluetooth && sameDevice
    }
    /// Voice processing captures from the output device. That is safe when the
    /// selected microphone is that same device, and for the built-in pair, which
    /// macOS already treats as one acoustic endpoint. A split route — Bluetooth
    /// headphones in, speakers out — would otherwise hear the speaker. A speaker
    /// with no input then delivers silence, so the call cannot recognize speech.
    var allowsVoiceProcessing: Bool {
        if usesBluetoothHeadset { return false }
        if sameDevice { return true }
        let builtIn = kAudioDeviceTransportTypeBuiltIn
        return input.transport == builtIn && output.transport == builtIn
    }
    static var current: Self {
        func device(_ selector: AudioObjectPropertySelector) -> AudioDeviceID {
            var property = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var value: AudioDeviceID = 0
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &value)
            return value
        }
        func endpoint(_ device: AudioDeviceID) -> Endpoint {
            var property = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyTransportType, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var transport: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            _ = AudioObjectGetPropertyData(device, &property, 0, nil, &size, &transport)
            property.mSelector = kAudioDevicePropertyDeviceUID
            var uid: CFString?
            size = UInt32(MemoryLayout<CFString?>.size)
            let status = withUnsafeMutablePointer(to: &uid) {
                AudioObjectGetPropertyData(device, &property, 0, nil, &size, $0)
            }
            return .init(id: device, transport: transport, uid: status == noErr ? (uid as String? ?? "") : "")
        }
        return .init(
            input: endpoint(device(kAudioHardwarePropertyDefaultInputDevice)),
            output: endpoint(device(kAudioHardwarePropertyDefaultOutputDevice)))
    }
}

/// Split routes keep the system aggregate: the selected microphone stays the
/// input, and speakers keep their own rate. Forcing VPIO there binds capture
/// to the output device. Headset capture is already isolated; a second VPIO
/// duplex path can also renegotiate Bluetooth playback to the microphone rate.
/// The built-in pair and any same-device route retain echo cancellation and
/// Apple's advanced/minimum ducking.
enum CallAudioPolicy {
    static func configure(_ input: AVAudioInputNode, route: CallAudioRoute = .current) throws {
        let process = route.allowsVoiceProcessing
        if input.isVoiceProcessingEnabled != process { try input.setVoiceProcessingEnabled(process) }
        if process {
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: true, duckingLevel: .min)
        }
    }
}
