import Foundation

enum ClawdExpressionScript {
    static func make(face:URL?,reduced:Bool,elapsed:Double,skin:ClawdProviderSkin = .plaude)->String? {
        let raw=face.flatMap { try? String(contentsOf:$0,encoding:.utf8) }
        let document=raw.flatMap { try? XMLDocument(xmlString:$0,options:.nodePreserveAll) }
        var markup=document?.rootElement()?.children?.map(\.xmlString).joined() ?? ""
        if skin == .codexDragon {
            markup = markup.replacingOccurrences(of: "fill=\"#000000\"", with: "fill=\"#0B122C\"")
        } else if skin == .antigravityCat {
            markup = markup.replacingOccurrences(of: "fill=\"#000000\"", with: "fill=\"#1C1236\"")
        }
        let name=face?.deletingPathExtension().lastPathComponent.replacingOccurrences(of:"clawd-call-face-",with:"") ?? "neutral"
        guard let code=try? String(contentsOf:ClawdAssets.directory.appendingPathComponent("call-performance.js"),encoding:.utf8),
              let data=try? JSONSerialization.data(withJSONObject:["name":name,"face":markup,"reduced":reduced,"elapsed":elapsed*1000]),
              let argument=String(data:data,encoding:.utf8) else { return nil }
        return "("+code+")("+argument+")"
    }
}
