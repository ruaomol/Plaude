import AppKit
import AVFAudio
import PiKit
@testable import Plaude

@main struct InterfaceSounds {
    static func main() throws {
        let rate = 22050.0
        var samples = [Float](), fingerprints = Set<Data>()
        let order: [ClaudeUICue] = [.launch,.discovery,.installed,.shared,.send,.complete,.attention,.allow,.decline,.copy,.workspaceTab,.teammate,.handoff,.settled]
        let all = order + ClaudeUICue.allCases.filter { !order.contains($0) }
        let mix = try ClaudeUIAudio.offlineMix(all,gain:0.76)
        for (cue, mixed) in zip(all, mix) {
            let wave = ClaudeUIAudio.synthesize(cue, sampleRate: rate)
            let peak = wave.map(abs).max() ?? 0
            guard peak > 0.02, peak < 0.5, wave.allSatisfy(\.isFinite),
                  abs(wave.last ?? 1) < 0.001,
                  fingerprints.insert(wave.withUnsafeBytes { Data($0) }).inserted else {
                throw RPCError("Invalid cue: " + cue.rawValue)
            }
            guard mixed.allSatisfy(\.isFinite), mixed.map(abs).max() ?? 0 > 0.01 else {
                throw RPCError("No mixer output for " + cue.rawValue)
            }
            samples += mixed
        }
        if CommandLine.arguments.contains("--preview") {
            let output = URL(fileURLWithPath: "Artifacts/Plaude-sounds.wav")
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
            let file = try AVAudioFile(forWriting: output, settings: [AVFormatIDKey:kAudioFormatLinearPCM, AVSampleRateKey:rate,
                AVNumberOfChannelsKey:1, AVLinearPCMBitDepthKey:16, AVLinearPCMIsFloatKey:false, AVLinearPCMIsBigEndianKey:false])
            let buffer = AVAudioPCMBuffer(pcmFormat:format, frameCapacity:AVAudioFrameCount(samples.count))!
            buffer.frameLength = buffer.frameCapacity
            for i in samples.indices { buffer.floatChannelData![0][i] = samples[i] }
            try file.write(from:buffer)
        }
        print("PASS: \(fingerprints.count) distinct waveforms through AVAudioEngine, peak and decay bounds")
    }
}
