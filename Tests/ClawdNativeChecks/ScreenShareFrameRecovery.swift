import Foundation
import CoreMedia
import CoreVideo
import ScreenCaptureKit
import ImageIO
@testable import Plaude

/// Feed the production capture queue through the callback sequence from a
/// source going blank and becoming visible again. No picker, capture
/// permission, physical display, microphone, or model request is used.
@main struct ScreenShareFrameRecovery {
    enum Pattern { case simple, colorNoise, blackAndWhiteNoise }
    static func makeSample(width:Int,height:Int,pattern:Pattern) throws -> CMSampleBuffer {
        var pixelBuffer:CVPixelBuffer?
        guard CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,nil,&pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer else { throw Failure("Pixel buffer allocation failed") }
        CVPixelBufferLockBaseAddress(pixelBuffer,[])
        let stride=CVPixelBufferGetBytesPerRow(pixelBuffer)/MemoryLayout<UInt32>.stride
        let pixels=CVPixelBufferGetBaseAddress(pixelBuffer)!.assumingMemoryBound(to:UInt32.self)
        var seed:UInt32=0xf3a92d71
        for y in 0..<height {
            for x in 0..<width {
                seed ^= seed << 13
                seed ^= seed >> 17
                seed ^= seed << 5
                switch pattern {
                case .simple:
                    let center=x>width/3 && x<width*2/3 && y>height/3 && y<height*2/3
                    pixels[y*stride+x] = center ? 0xff202020 : 0xffe8e8e8
                case .colorNoise:
                    pixels[y*stride+x] = 0xff000000 | (seed & 0xffffff)
                case .blackAndWhiteNoise:
                    pixels[y*stride+x] = seed & 1 == 0 ? 0xff000000 : 0xffffffff
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer,[])
        var format:CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator:nil,imageBuffer:pixelBuffer,formatDescriptionOut:&format)
        var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:1),presentationTimeStamp:.zero,decodeTimeStamp:.invalid)
        var sample:CMSampleBuffer?
        guard let format,
              CMSampleBufferCreateReadyWithImageBuffer(allocator:nil,imageBuffer:pixelBuffer,formatDescription:format,sampleTiming:&timing,sampleBufferOut:&sample) == noErr,
              let sample else { throw Failure("Sample buffer creation failed") }
        return sample
    }
    static func send(_ status:SCFrameStatus,_ sample:CMSampleBuffer,to output:ClawdScreenOutput) {
        let info=(CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:true)! as NSArray)[0] as! NSMutableDictionary
        info[SCStreamFrameInfo.status.rawValue]=status.rawValue
        output.consume(sample)
    }
    struct Failure:Error {
        let message:String
        init(_ message:String) { self.message=message }
    }
    static func main() throws {
        let ordinary=try makeSample(width:1280,height:720,pattern:.simple)
        let dense=try makeSample(width:1280,height:1280,pattern:.colorNoise)
        let extreme=try makeSample(width:1280,height:1280,pattern:.blackAndWhiteNoise)
        let frames=ClawdScreenFrames()
        let generation=UUID()
        frames.reset(generation)
        let output=ClawdScreenOutput(frames:frames,generation:generation)
        let recovery=output.queue.sync {
            let start=ProcessInfo.processInfo.systemUptime
            send(.complete,ordinary,to:output)
            let initial=frames.latest(generation)
            let firstMS=(ProcessInfo.processInfo.systemUptime-start)*1000
            send(.complete,dense,to:output)
            let held=frames.latest(generation)
            send(.blank,ordinary,to:output)
            let revoked=frames.latest(generation) == nil
            let resumedAt=ProcessInfo.processInfo.systemUptime
            send(.complete,ordinary,to:output)
            send(.idle,ordinary,to:output)
            let resumed=frames.latest(generation)
            let resumedMS=(ProcessInfo.processInfo.systemUptime-resumedAt)*1000
            return (initial:initial,firstMS:firstMS,held:held,revoked:revoked,resumed:resumed,resumedMS:resumedMS)
        }
        let denseGeneration=UUID()
        frames.reset(denseGeneration)
        let denseOutput=ClawdScreenOutput(frames:frames,generation:denseGeneration)
        let denseMS=denseOutput.queue.sync {
            let start=ProcessInfo.processInfo.systemUptime
            send(.complete,dense,to:denseOutput)
            return (ProcessInfo.processInfo.systemUptime-start)*1000
        }
        let denseFrame=frames.latest(denseGeneration)
        let denseRaster=denseFrame.flatMap { frame -> CGImage? in
            guard let data=Data(base64Encoded:frame.block["data"].string),
                  let source=CGImageSourceCreateWithData(data as CFData,nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source,0,nil)
        }
        let denseFits=denseFrame.map { $0.bytes<=400_000 } == true && denseRaster?.width == 1280 && denseRaster?.height == 1280
        let ordinaryThrottled=recovery.initial?.digest == recovery.held?.digest && recovery.initial != nil
        let recovered=recovery.resumed?.digest == recovery.initial?.digest && recovery.resumed != nil
        guard let prior=recovery.initial else { throw Failure("Initial ordinary frame unavailable") }
        // Seed the last successful frame with a new sink so the newer sample
        // cannot be suppressed by the cadence guard. The extreme raster may
        // exceed even the smallest allowed JPEG. Either a new picture or no
        // picture is correct. An idle callback must never renew the old one.
        let failureGeneration=UUID()
        frames.reset(failureGeneration)
        frames.put(.init(generation:failureGeneration,block:prior.block,capturedAt:prior.capturedAt,
                         bytes:prior.bytes,digest:prior.digest),at:ProcessInfo.processInfo.systemUptime)
        let failureOutput=ClawdScreenOutput(frames:frames,generation:failureGeneration)
        failureOutput.queue.sync {
            send(.complete,extreme,to:failureOutput)
            send(.idle,extreme,to:failureOutput)
        }
        let afterExtreme=frames.latest(failureGeneration)
        let extremeRevokedPrior=afterExtreme?.digest != prior.digest
        let passed=ordinaryThrottled && recovery.revoked && recovered && denseFits && extremeRevokedPrior
        let report:[String:Any]=[
            "ordinaryBytes":prior.bytes,"ordinaryEncodeMS":recovery.firstMS,"ordinaryThrottled":ordinaryThrottled,
            "blankRevokedPreviousFrame":recovery.revoked,"resumeRestoredFrame":recovered,"resumeMS":recovery.resumedMS,
            "denseBytes":denseFrame?.bytes ?? 0,"denseEncodeMS":denseMS,"denseFrameFitsOriginalRasterAndBudget":denseFits,
            "extremeFrameBytes":afterExtreme?.bytes ?? 0,"extremeRevokedPrior":extremeRevokedPrior,"passed":passed
        ]
        print(String(decoding:try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys]),as:UTF8.self))
        if !passed { exit(1) }
    }
}
