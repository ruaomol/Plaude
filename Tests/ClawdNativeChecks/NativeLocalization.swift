import AppKit
import SwiftUI
import Vision

/// Run inside a fixture bundle generated from the shared dictionary. OCR checks
/// the rendered native text so missing SwiftUI catalogs cannot pass unnoticed.
@main struct NativeLocalizationChecks {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        for (locale,expected) in [("zh-CN","用量"),("en-US","Usage"),("ja-JP","使用量")] {
            let renderer=ImageRenderer(content:Text("用量").font(.system(size:24)).frame(width:280,height:80).background(.white).foregroundStyle(.black).environment(\.locale,Locale(identifier:locale)))
            renderer.scale=2
            let request=VNRecognizeTextRequest();request.recognitionLevel = .accurate
            request.recognitionLanguages=[locale];request.usesLanguageCorrection=false
            try VNImageRequestHandler(cgImage:renderer.cgImage!).perform([request])
            let text=(request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined()
            precondition(text==expected,"Native rendered text did not follow \(locale): \(text)")
        }
        print("PASS: rendered native SwiftUI text uses the shared Chinese, English and Japanese catalogs, verified by OCR")
    }
}
