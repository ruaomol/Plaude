import AppKit
import AVFoundation
import Speech
@testable import Plaude

/// Feeds a spoken fixture in real time through the production macOS analyzers.
@main struct CallSpeechCheck {
    @MainActor static func main() async throws {
        guard #available(macOS 26.0,*) else { return }
        _ = NSApplication.shared
        let url=URL(fileURLWithPath:CommandLine.arguments[1])
        let speech=NativeCallSpeech(audioFileURL:url)
        let start=ProcessInfo.processInfo.systemUptime
        var endpoint:Double?,firstPartial:Double?,ready:Double?
        var utterances:[[String:Any]]=[]
        var diagnostics:[String]=[]
        speech.onDiagnostic = { diagnostics.append($0) }
        speech.onStatus = { _ in ready=ProcessInfo.processInfo.systemUptime-start }
        speech.onPartial = { text in if !text.isEmpty,firstPartial == nil { firstPartial=ProcessInfo.processInfo.systemUptime-start } }
        speech.onEndpoint = { endpoint=ProcessInfo.processInfo.systemUptime }
        speech.onUtterance = { text in
            utterances.append(["text":text,"endpointToTextMS":endpoint.map { (ProcessInfo.processInfo.systemUptime-$0)*1000 } ?? -1])
        }
        var error:String?
        speech.onError = { error=$0 }
        speech.start()
        let file=try AVAudioFile(forReading:url)
        let duration=Double(file.length)/file.processingFormat.sampleRate
        while ProcessInfo.processInfo.systemUptime-start<duration+20,error == nil {
            try await Task.sleep(for:.milliseconds(100))
            if ready != nil,ProcessInfo.processInfo.systemUptime-start>ready!+duration+3 { break }
        }
        speech.cancel()
        let recognized=utterances.map { $0["text"] as! String }.joined()
        let valid:Bool
        if url.lastPathComponent.contains("multi") {
            valid=utterances.count == 2 && recognized.components(separatedBy:"今天工作有点累").count == 2 && recognized.components(separatedBy:"我想和你聊两句").count == 2
        } else { valid=recognized.contains("今天工作有点累") && recognized.contains("我想和你聊两句") }
        let result:[String:Any]=["passed":valid,"warmupMS":ready.map { $0*1000 } ?? -1,"firstPartialMS":firstPartial.map { $0*1000 } ?? -1,"duration":duration,"utterances":utterances,"error":error ?? "","diagnostics":diagnostics]
        let data=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:URL(fileURLWithPath:"Artifacts/eidolon-research/speech-latency.json"))
        print(String(decoding:data,as:UTF8.self))
        if result["passed"] as? Bool != true { exit(1) }
    }
}
