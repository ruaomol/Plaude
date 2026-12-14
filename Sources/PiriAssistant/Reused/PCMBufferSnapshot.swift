import AVFoundation

enum PCMBufferSnapshot {
    /// Copy byte buffers, rather than assuming every channel pointer is non-null.
    /// Returning the original buffer on failure would share mutable analyzer input.
    static func copy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard source.frameLength > 0,
            let result = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength)
        else { return nil }
        result.frameLength = source.frameLength
        let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: source.audioBufferList))
        let output = UnsafeMutableAudioBufferListPointer(result.mutableAudioBufferList)
        guard input.count == output.count else { return nil }
        for index in input.indices {
            let bytes = Int(input[index].mDataByteSize)
            guard bytes > 0, bytes <= Int(output[index].mDataByteSize),
                let from = input[index].mData, let to = output[index].mData
            else { return nil }
            to.copyMemory(from: from, byteCount: bytes)
        }
        return result
    }
}
