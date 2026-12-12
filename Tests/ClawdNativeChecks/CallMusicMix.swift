import AVFAudio
import Darwin
@testable import Plaude

@main struct CallMusicMixChecks {
    static func main() async {
        let ring = CallMusicRing(frames: 32)
        var input = [Float](repeating: 0, count: 8)
        input[0] = 0.5
        input[1] = -0.25
        input[2] = 0.125
        input[3] = 0.0625
        let wrote = input.withUnsafeBufferPointer { ring.writeInterleaved($0.baseAddress!, frames: 4) }
        precondition(wrote == 4)
        let format = AVAudioFormat(standardFormatWithSampleRate: CallMusicRoute.sampleRate, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8)!
        precondition(ring.take(into: buffer) == 4)
        precondition(buffer.floatChannelData![0][0] == 0.5)
        precondition(buffer.floatChannelData![1][0] == -0.25)
        precondition(buffer.floatChannelData![0][1] == 0.125)
        let graph = ClawdAudioGraph()
        let flag = CallMusicRoute.flag
        let before = (try? String(contentsOfFile: flag, encoding: .utf8)) ?? ""
        await graph.prepareMixNodesForTests()
        precondition(!graph.isRunning, "Installing the music mix started the audio device")
        let after = (try? String(contentsOfFile: flag, encoding: .utf8)) ?? ""
        precondition(after == before, "A silent graph install redirected live call music")
        precondition(CallMusicRoute.fifo == "/tmp/plaude-call-mix-\(getuid()).pcm")
        precondition(CallMusicRoute.duckGain > 0 && CallMusicRoute.duckGain < 1)
        print("PASS: music PCM ring; mix nodes installed without starting the engine or touching the live call fifo")
    }
}
