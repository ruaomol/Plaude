import Foundation

/// A call keeps speaking across native tool boundaries. Infrastructure rounds
/// may contain several acknowledgements. Keep the first live, hold subsequent
/// blocks until the actual outcome is known, and close with one spoken goodbye.
/// This is display-only: the authoritative transcript remains untouched.
public enum CompanionReplyProjection {
    private static func spoken(_ value: String,includingExpressions:Bool) -> String {
        // The native output hook consumes complete state trailers. Hide the
        // same trailer while it is still arriving, including partial open tags.
        if let marker = value.range(of: "<call-state") { return spoken(String(value[..<marker.lowerBound]),includingExpressions:includingExpressions) }
        if let opening=value.lastIndex(of:"<"), "<call-state".hasPrefix(String(value[opening...])) {
            return spoken(String(value[..<opening]),includingExpressions:includingExpressions)
        }
        return (includingExpressions ? value:CompanionExpressionProjection.parse(value).text).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func endingReceipt(_ value:JSON)->Bool {
        switch value {
        case .object(let fields): return fields["ending_after_reply"] == .bool(true) || fields.values.contains(where:endingReceipt)
        case .array(let values): return values.contains(where:endingReceipt)
        case .string(let text):
            guard let data=text.data(using:.utf8),let decoded=try? JSONDecoder().decode(JSON.self,from:data) else {
                // Pi ACP presents a native JSON tool result as these field
                // lines. This is only the owned control's completed output;
                // actual hangup still requires the separate ordinal receipt.
                return text.split(separator:"\n").contains { $0.trimmingCharacters(in:.whitespacesAndNewlines) == "- **ending_after_reply:** True" }
            }
            return endingReceipt(decoded)
        default: return false
        }
    }
    public static func project(_ items:[TranscriptItem],streaming:Bool=false,includingExpressions:Bool=false,bilingual:Bool=false,detectLanguageTags:Bool=false)->[TranscriptItem] {
        var result=items,start=0
        let lastBoundary=items.lastIndex(where: { $0.isDialogueBoundary }) ?? 0
        while start<items.count {
            let end=items.indices.first(where: { $0>start && items[$0].isDialogueBoundary }) ?? items.count
            let turn=items[start..<end]
            let ending=turn.contains { $0.kind == .tool && $0.toolName == "end_voice_call" && !$0.isToolPending && ($0.content.contains(where:endingReceipt) || endingReceipt(.string($0.text))) }
            var previous="",seenAssistant=false,seenTool=false
            for index in start..<end {
                let source=items[index]
                if source.kind == .tool { seenTool=true }
                guard source.kind == .assistant else { continue }
                let value=spoken(source.text,includingExpressions:includingExpressions)
                result[index].text=value
                if seenAssistant && (ending || streaming && start>=lastBoundary && seenTool) { result[index].text="";continue }
                if !previous.isEmpty,previous.hasPrefix(value) { result[index].text="";continue }
                if !previous.isEmpty,value.hasPrefix(previous) { result[index].text=String(value.dropFirst(previous.count)) }
                if !value.isEmpty { seenAssistant=true;previous=value }
            }
            if detectLanguageTags || bilingual {
                let wire = result[start..<end].filter { $0.kind == .assistant && !$0.text.isEmpty }.map(\.text)
                let parsed = CompanionBilingualReply.parse(wire.joined(separator:"\n\n"))
                if parsed.containsLanguageTags || (bilingual && start >= lastBoundary) {
                    let finished = !streaming || start < lastBoundary
                    for index in start..<end where result[index].kind == .assistant {
                        result[index].text = CompanionBilingualReply.parse(result[index].text, finished: finished).caption
                    }
                }
            }
            start=end
        }
        return result
    }
    public static func text(_ items:[TranscriptItem],streaming:Bool=false,includingExpressions:Bool=false,detectLanguageTags:Bool=false)->String {
        project(items,streaming:streaming,includingExpressions:includingExpressions,detectLanguageTags:detectLanguageTags)
            .filter { $0.kind == .assistant && !$0.text.isEmpty }.map(\.text).joined(separator:"\n\n")
    }
}
