import PiKit
import AppKit
import SwiftUI
import CoreText

/// Original OFL Fusion Pixel faces. Register privately; never install a system
/// font. Body and caption use their own 12px/10px source grids.
enum ClawdTypography {
    private static let names:[Int:String] = {
        let bundled=Bundle.main.resourceURL?.appendingPathComponent("Companion/Typography")
        let source=PlaudeEdition.resourceRoot.appendingPathComponent("Resources/Companion/Typography")
        let folder=bundled.flatMap { FileManager.default.fileExists(atPath:$0.path) ? $0:nil } ?? source
        var result:[Int:String]=[:]
        for file in (try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [] where file.pathExtension == "otf" {
            CTFontManagerRegisterFontsForURL(file as CFURL,.process,nil)
            guard let descriptors=CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor],
                  let descriptor=descriptors.first,let name=CTFontDescriptorCopyAttribute(descriptor,kCTFontNameAttribute) as? String else { continue }
            result[file.lastPathComponent.contains("10px") ? 10:12]=name
        }
        return result
    }()
    static var available:Bool { names[10] != nil && names[12] != nil }
    static func pixelFont(_ size:CGFloat,small:Bool=false)->NSFont {
        let size=(size*2).rounded()/2
        return names[small ? 10:12].flatMap { NSFont(name:$0,size:size) } ?? .monospacedSystemFont(ofSize:size,weight:.regular)
    }
    static func nsFont(_ size:CGFloat,small:Bool=false)->NSFont { Theme.nsSans(max(small ? 10:11.5,size)) }
    static func font(_ size:CGFloat,small:Bool=false)->Font { Font(nsFont(size,small:small)) }
}

struct ClawdTextEdges:Equatable {
    var top=false
    var bottom=false
}

/// Fade the text viewport only. Buttons, bubble chrome and the tail keep their
/// full opacity, and reaching the scroll boundary removes the corresponding fade.
struct ClawdTextOverflowFade:ViewModifier {
    var edges:ClawdTextEdges
    var depth:CGFloat=12
    func body(content:Content)->some View {
        content.mask {
            GeometryReader { geometry in
                let fraction=min(0.45,depth/max(1,geometry.size.height))
                LinearGradient(stops:[
                    .init(color:edges.top ? .clear:.black,location:0),
                    .init(color:edges.top ? .clear:.black,location:edges.top ? fraction * 0.22:0),
                    .init(color:edges.top ? .black.opacity(0.42):.black,location:edges.top ? fraction * 0.60:0),
                    .init(color:.black,location:edges.top ? fraction:0),
                    .init(color:.black,location:edges.bottom ? 1-fraction:1),
                    .init(color:edges.bottom ? .black.opacity(0.42):.black,location:edges.bottom ? 1-fraction * 0.60:1),
                    .init(color:edges.bottom ? .clear:.black,location:edges.bottom ? 1-fraction * 0.22:1),
                    .init(color:edges.bottom ? .clear:.black,location:1)
                ],startPoint:.top,endPoint:.bottom)
            }
        }
    }
}
