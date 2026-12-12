import AVFAudio
@testable import Plaude

@main struct CharacterPlaybackContinuityChecks {
    static func main() async throws {
        let engine = AVAudioEngine()
        let graph = ClawdAudioGraph(makeEngine: { engine })
        await graph.prepareMixNodesForTests()
        let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 2048)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048)!

        func render(_ count: AVAudioFrameCount) throws -> [Float] {
            let status = try engine.renderOffline(count, to: buffer)
            precondition(status == .success)
            return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }

        // Begin with only one packet. It must be heard without waiting for
        // any further synthesis, even when the next packet is irregular.
        let first = (0..<511).map { Float($0) / 4096 + 0.125 }
        let second = (0..<739).map { Float($0) / 4096 + 0.4 }
        graph.playCharacterPCM(first, volume: 1)
        await graph.drain()
        let head = try render(128)
        precondition(head == Array(first.prefix(128)), "First packet did not start immediately")
        graph.playCharacterPCM(second, volume: 1)
        await graph.drain()
        let joined = head + (try render(2048))
        precondition(Array(joined.prefix(first.count + second.count)) == first + second,
                     "Queued packets were dropped, overlapped or separated by silence")

        // A late packet must resume once available. A voice stop must then
        // clear its remaining audio and queued packets before the next reply.
        let delayed = [Float](repeating: 0.23, count: 968)
        graph.playCharacterPCM(delayed, volume: 1)
        await graph.drain()
        let resumed = try render(128)
        precondition(resumed == Array(delayed.prefix(128)), "Late PCM did not resume playback")
        graph.playCharacterPCM(second, volume: 1)
        graph.stop(voiceOnly: true)
        graph.playCharacterPCM(first, volume: 1)
        await graph.drain()
        let afterBargeIn = try render(2048)
        precondition(Array(afterBargeIn.prefix(first.count)) == first, "Old PCM survived a voice stop")
        precondition(afterBargeIn.dropFirst(first.count).allSatisfy { $0 == 0 }, "Stopped PCM leaked after the next reply")
        print("PASS: first-packet start, sample-contiguous queued PCM, late append, voice-stop isolation")
    }
}
