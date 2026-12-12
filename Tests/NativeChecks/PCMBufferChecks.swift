import AVFoundation
import Foundation

@main struct PCMBufferChecks {
    static func main() {
        var combinations = 0
        for format in [AVAudioCommonFormat.pcmFormatFloat32, .pcmFormatFloat64, .pcmFormatInt16, .pcmFormatInt32] {
            for channels: AVAudioChannelCount in [1, 2] {
                for interleaved in [false, true] {
                    guard let format = AVAudioFormat(commonFormat: format, sampleRate: 16_000, channels: channels, interleaved: interleaved),
                          let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 128) else { continue }
                    precondition(PCMBufferSnapshot.copy(source) == nil)
                    source.frameLength = 65
                    let buffers = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
                    for (index, buffer) in buffers.enumerated() {
                        buffer.mData!.initializeMemory(as: UInt8.self, repeating: UInt8(index + 17), count: Int(buffer.mDataByteSize))
                    }
                    DispatchQueue.concurrentPerform(iterations: 100) { _ in
                        let copies = (0..<3).map { _ in PCMBufferSnapshot.copy(source)! }
                        for copy in copies {
                            let copied = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
                            precondition(copy.frameLength == source.frameLength && copied.count == buffers.count)
                            for index in copied.indices {
                                precondition(copied[index].mData != buffers[index].mData)
                                precondition(copied[index].mDataByteSize == buffers[index].mDataByteSize)
                                precondition(memcmp(copied[index].mData!, buffers[index].mData!, Int(buffers[index].mDataByteSize)) == 0)
                            }
                        }
                    }
                    combinations += 1
                }
            }
        }
        print("PASS: \(combinations) PCM layouts, 4,800 owned-buffer copies, empty frames and concurrent independent readers.")
    }
}
