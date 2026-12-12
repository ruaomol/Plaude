import AVFAudio
import PlaudeAudioTap

extension AVAudioNode {
    func installPlaudeTap(onBus bus: AVAudioNodeBus, bufferSize: AVAudioFrameCount, format: AVAudioFormat? = nil,
                           _ receive: @escaping AVAudioNodeTapBlock) throws {
        guard let nativeBus = UInt(exactly: bus) else { throw NSError(domain: "Plaude.AudioTap", code: 3) }
        if let error = PlaudeInstallAudioTap(self, nativeBus, bufferSize, format, receive) {
            throw error
        }
    }
}
