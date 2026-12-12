import AVFAudio
@testable import Plaude

@main
struct AudioTapFailure {
    static func main() throws {
        // AVFAudio validates tap ownership on an attached mixer without
        // starting the engine or opening an input/output device.
        let engine = AVAudioEngine()
        let mixer = AVAudioMixerNode()
        engine.attach(mixer)
        try mixer.installPlaudeTap(onBus: 0, bufferSize: 8_192) { _, _ in }
        do {
            try mixer.installPlaudeTap(onBus: 0, bufferSize: 8_192) { _, _ in }
            preconditionFailure("AVFAudio accepted a second tap on the same bus")
        } catch {
            print("Duplicate tap rejected as a recoverable error \((error as NSError).code)")
        }
        mixer.removeTap(onBus: 0)
        try mixer.installPlaudeTap(onBus: 0, bufferSize: 8_192) { _, _ in }
        mixer.removeTap(onBus: 0)
    }
}
