import AppKit
import AVFAudio
import PiKit
@testable import Plaude

@main struct InterfaceSounds {
    static func main() throws {
        let rate = 22050.0
        var samples = [Float](), fingerprints = Set<Data>()
        let order: [ClaudeUICue] = [.launch,.launchLanding,.pageTurn,.installed,.shared,.send,.complete,.attention,.allow,.decline,.copy,.workspaceTab,.teammate,.handoff,.settled]
        let all = (order + ClaudeUICue.allCases.filter { !order.contains($0) }).filter(\.isAudible)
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
            let adjacent = zip(wave.dropFirst(), wave)
            let edges = adjacent.map { Double($0 - $1) }
            let edgePower = edges.reduce(0.0) { $0 + $1 * $1 }
            let signalPower = wave.reduce(0.0) { $0 + Double($1 * $1) }
            guard edgePower / max(signalPower, 1e-12) < 0.26 else {
                throw RPCError("Needlessly bright or sharp cue: " + cue.rawValue)
            }
            samples += mixed
        }
        guard ClaudeUIAudio.synthesize(.discovery).isEmpty, ClaudeUICue.pageTurn.minimumInterval >= 0.90 else {
            throw RPCError("Discovery must stay silent and page-turn foley must be rate limited")
        }
        let turn = ClaudeUIAudio.synthesize(.pageTurn, sampleRate: rate)
        guard turn.count > Int(rate*0.26), turn.count < Int(rate*0.31),
              turn.dropFirst(Int(rate*0.11)).prefix(Int(rate*0.07)).map(abs).max() ?? 0 > 0.012,
              turn.suffix(Int(rate*0.020)).map(abs).max() ?? 1 < 0.006 else {
            throw RPCError("Page-turn crest and quiet settling missing")
        }
        let launch = ClaudeUIAudio.synthesize(.launch, sampleRate: rate)
        guard launch.prefix(Int(rate * 0.03)).allSatisfy({ abs($0) < 0.000001 }),
              launch.map(abs).max() ?? 0 > 0.020,
              launch.suffix(Int(rate * 0.015)).allSatisfy({ abs($0) < 0.000001 }) else {
            throw RPCError("Launch should use one dry wooden contact with a quiet tail")
        }
        let muted = try ClaudeUIAudio.offlineMix([.launch, .panelOpen], gain: 0)
        guard muted.joined().allSatisfy({ abs($0) < 0.000001 }) else { throw RPCError("Muted mixer emitted audio") }
        let quiet = try ClaudeUIAudio.offlineMix([.send], gain: 0.35)[0].map(abs).max() ?? 0
        let audible = try ClaudeUIAudio.offlineMix([.send], gain: 0.70)[0].map(abs).max() ?? 0
        guard quiet > 0.005, abs(audible / quiet - 2) < 0.04 else {
            throw RPCError("Rendered amplitude did not follow the interface volume")
        }
        if CommandLine.arguments.contains("--preview") {
            let output = URL(fileURLWithPath: "Artifacts/Plaude-sounds-warm.wav")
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
