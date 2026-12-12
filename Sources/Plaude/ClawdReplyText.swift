import Foundation
import PiKit

/// Keep the full response (including code and whitespace) in the reader. File
/// destinations use the same parser as main-window delivery discovery; only
/// their short labels enter TextKit. Real file cards come from AppStore.
enum ClawdReplyText {
    static func display(_ source:String,files:[LocalArtifact]=[])->String {
        var text=LocalArtifact.compactFileLinks(in:source)
        // Tools sometimes emit a literal path instead of a Markdown link.
        // Only actual, discovered deliverables are replaced; code and other
        // response content keep their original formatting.
        for file in files {
            for path in Set([file.url.absoluteString,file.url.path]) {
                text=text.replacingOccurrences(of:path,with:file.name)
            }
        }
        return text
    }
}
