import SwiftUI
import PiKit
import AppKit
import QuickLookThumbnailing

/// A compact counterpart to DeliverableCard: the same real file metadata and
/// scoped preview action using the shared native component palette. One card represents a
/// delivery; multiple files remain browsable inside its preview.
struct ClawdDeliveryCard:View {
    let files:[LocalArtifact]
    @ObservedObject var model:ClawdBubbleModel
    private var m:ClawdSurfaceMetrics { model.metrics }
    @ViewState private var hovered=false
    static let height:CGFloat=44
    static func isImage(_ file:LocalArtifact)->Bool { ["png","jpg","jpeg","webp","gif","heic"].contains(file.fileExtension) }
    static func height(for files:[LocalArtifact])->CGFloat { files.first.map(isImage) == true ? 136:height }
    var body:some View {
        if let file=files.first {
            if Self.isImage(file) { ClawdDeliveredImage(file:file,files:files,model:model) }
            else { ClawdButton(sound:nil) { model.openDelivery?(files) } label: {
                HStack(spacing:6*m.scale) {
                    ClawdFileMiniature(file:file).frame(width:28*m.scale,height:32*m.scale)
                        .offset(y:hovered && !model.reduced ? -1*m.scale:0)
                    VStack(alignment:.leading,spacing:2*m.scale) {
                        Text(file.presentationTitle).font(ClawdTypography.font(m.smallFont,small:true))
                            .foregroundStyle(ClawdChrome.ink).lineLimit(1).truncationMode(.middle)
                        Text(file.sizeLabel)
                            .font(ClawdTypography.font(8*m.scale,small:true)).foregroundStyle(ClawdChrome.secondary).lineLimit(1)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if files.count>1 {
                        Text("+\(files.count-1)").font(ClawdTypography.font(9*m.scale,small:true)).foregroundStyle(ClawdChrome.secondary)
                    }
                    ClawdSymbol(kind:.reply).frame(width:9*m.scale,height:9*m.scale).foregroundStyle(model.providerSkin.bubbleAccent)
                }.padding(.horizontal,5*m.scale).frame(maxWidth:.infinity).frame(height:Self.height*m.scale)
                    .background(ClawdBubbleShape(tailX:0,showsTail:false,corner:3).fill(ClawdChrome.faceShade.opacity(hovered ? 0.85:0.45)))
                    .overlay(ClawdBubbleShape(tailX:0,showsTail:false,corner:3).stroke(ClawdChrome.line.opacity(0.65),lineWidth:0.5*m.scale))
                    .contentShape(Rectangle())
            }.buttonStyle(ClawdButtonStyle()).onHover { hovered=$0 }
                .animation(model.reduced ? nil:.easeOut(duration:0.14),value:hovered)
                .help(InterfaceLanguage.text("预览交付的文件",locale:model.locale))
                .accessibilityIdentifier("ClawdDeliveryCard")
                .accessibilityLabel(InterfaceLanguage.text("预览交付的文件",locale:model.locale)+" · "+file.name+(files.count>1 ? " +\(files.count-1)":""))
            }
        }
    }
}


/// File miniatures share paper, cloth and terracotta surfaces with daydreams.
/// Their interior describes the file format; no system icon or emoji is used.
enum ClawdFileKind:CaseIterable {
    case document,code,image,table,slides,pdf,archive,audio,video
    init(_ ext:String) {
        switch ext.lowercased() {
        case "png","jpg","jpeg","gif","webp","heic","tif","tiff","svg":self = .image
        case "swift","py","js","ts","tsx","jsx","css","json","yaml","yml","toml","xml","sh","rs","go","sql":self = .code
        case "xlsx","xls","csv","numbers":self = .table
        case "pptx","ppt","key":self = .slides
        case "pdf":self = .pdf
        case "zip","gz","tar","7z":self = .archive
        case "mp3","wav","m4a","aiff","flac","ogg":self = .audio
        case "mp4","mov","webm","mkv":self = .video
        default:self = .document
        }
    }
    var symbol:String {
        switch self {
        case .code:return "CodeBrackets"
        case .image:return "Image"
        case .table:return "Table"
        case .slides:return "Chart"
        case .archive:return "Archive"
        case .audio:return "Voice"
        case .video:return "Play"
        case .document,.pdf:return "File"
        }
    }
    var tint:Color {
        switch self {
        case .table:return Theme.adaptive(0x6e8272,0x9cac9d)
        case .code:return Theme.adaptive(0x6c7992,0x9aa9bf)
        case .image:return Theme.adaptive(0x8d7896,0xb39bbd)
        default:return Theme.clay
        }
    }
}

/// Continuous paper contour, folded corner and the original CDS outline glyph.
/// No pixel grid, quantized rectangles, OS icon or emoji enters this asset.
struct ClawdFileArt:View {
    var kind:ClawdFileKind = .document
    var body:some View {
        GeometryReader { geometry in
            let w=geometry.size.width,h=geometry.size.height
            ZStack {
                ClawdFilePaper().fill(Theme.surface)
                    .overlay(ClawdFilePaper().stroke(Theme.border,lineWidth:0.7))
                Path { p in
                    p.move(to:CGPoint(x:w*0.67,y:0.7));p.addLine(to:CGPoint(x:w*0.67,y:h*0.22))
                    p.addQuadCurve(to:CGPoint(x:w*0.74,y:h*0.27),control:CGPoint(x:w*0.67,y:h*0.27))
                    p.addLine(to:CGPoint(x:w-0.7,y:h*0.27))
                }.stroke(Theme.border,style:StrokeStyle(lineWidth:0.7,lineCap:.round,lineJoin:.round))
                CDSIcon(symbol:kind.symbol,size:w*0.5).foregroundStyle(kind.tint)
                    .offset(y:h*0.09)
            }.shadow(color:.black.opacity(0.035),radius:1,y:1)
        }.accessibilityHidden(true)
    }
}
private struct ClawdFilePaper:Shape {
    func path(in rect:CGRect)->Path {
        let r=rect.insetBy(dx:0.7,dy:0.7),fold=CGPoint(x:r.minX+r.width*0.67,y:r.minY+r.height*0.27),radius=min(3,r.width*0.12)
        var p=Path();p.move(to:CGPoint(x:r.minX+radius,y:r.minY))
        p.addLine(to:CGPoint(x:fold.x,y:r.minY));p.addLine(to:CGPoint(x:r.maxX,y:fold.y))
        p.addLine(to:CGPoint(x:r.maxX,y:r.maxY-radius));p.addQuadCurve(to:CGPoint(x:r.maxX-radius,y:r.maxY),control:CGPoint(x:r.maxX,y:r.maxY))
        p.addLine(to:CGPoint(x:r.minX+radius,y:r.maxY));p.addQuadCurve(to:CGPoint(x:r.minX,y:r.maxY-radius),control:CGPoint(x:r.minX,y:r.maxY))
        p.addLine(to:CGPoint(x:r.minX,y:r.minY+radius));p.addQuadCurve(to:CGPoint(x:r.minX+radius,y:r.minY),control:CGPoint(x:r.minX,y:r.minY));p.closeSubpath();return p
    }
}

/// Real image previews preserve their proportions and interpolate smoothly.
/// The fallback is the same authored vector paper, never a pixel miniature.
struct ClawdFileMiniature:View {
    let file:LocalArtifact
    @ViewState private var image:NSImage?
    var body:some View {
        ZStack {
            ClawdFileArt(kind:.init(file.fileExtension))
            if let image {
                Image(nsImage:image).resizable().interpolation(.high).scaledToFit().padding(3)
                    .background(Theme.surface,in:RoundedRectangle(cornerRadius:3))
                    .clipShape(RoundedRectangle(cornerRadius:3))
                    .transition(.opacity)
            }
        }.task(id:file.revision) {
            image=nil
            guard file.isImage,file.byteCount<=20*1024*1024 else { return }
            let request=QLThumbnailGenerator.Request(fileAt:file.url,size:CGSize(width:90,height:110),scale:2,representationTypes:.thumbnail)
            guard let thumbnail=try? await QLThumbnailGenerator.shared.generateBestRepresentation(for:request),!Task.isCancelled else { return }
            withAnimation(.easeOut(duration:0.15)) { image=thumbnail.nsImage }
        }.accessibilityHidden(true)
    }
}


/// Images remain media in the anchored bubble, without a file card or title row.
private struct ClawdDeliveredImage:View {
    let file:LocalArtifact
    let files:[LocalArtifact]
    @ObservedObject var model:ClawdBubbleModel
    @ViewState private var image:NSImage?
    var body:some View {
        Button { model.openDelivery?(files) } label: {
            Group {
                if let image { Image(nsImage:image).resizable().aspectRatio(contentMode:.fit) }
                else { RoundedRectangle(cornerRadius:7).fill(ClawdChrome.faceShade) }
            }.frame(maxWidth:.infinity).frame(height:136*model.metrics.scale)
                .clipShape(RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(InterfaceLanguage.text("预览图片",locale:model.locale))
        .task(id:file.revision) {
            image=nil
            let revision=file.revision,url=file.url
            let data=await Task.detached(priority:.utility) { try? Data(contentsOf:url,options:.mappedIfSafe) }.value
            guard !Task.isCancelled,LocalArtifact(url:url)?.revision == revision,let data,data.count<=25*1024*1024 else { return }
            image=NSImage(data:data)
        }
    }
}
