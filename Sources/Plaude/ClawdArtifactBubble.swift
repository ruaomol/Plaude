import SwiftUI
import AppKit
import PiKit

/// File content uses the project's native/scoped renderers. This view owns no
/// AppStore preview selection, so it never opens or changes the main window.
struct ClawdArtifactBubble: View {
    @ObservedObject var model: ClawdBubbleModel
    @ViewState private var text: String?
    @ViewState private var loaded = false
    @ViewState private var image: NSImage?
    private var file: LocalArtifact? { model.artifacts.indices.contains(model.artifactIndex) ? model.artifacts[model.artifactIndex] : nil }
    private var m: ClawdSurfaceMetrics { model.metrics }
    var body: some View {
        VStack(spacing: 7*m.scale) {
            HStack(spacing: 6*m.scale) {
                if image == nil { ClawdFileArt(kind:.init(file?.fileExtension ?? "")).frame(width: 22*m.scale,height: 26*m.scale) }
                Text(file?.name ?? InterfaceLanguage.text("文件已不可用",locale:model.locale)).font(ClawdTypography.font(m.font)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:0)
                ClawdButton { model.dismiss?() } label: { ClawdSymbol(kind:.close).frame(width:12*m.scale,height:12*m.scale).padding(3*m.scale) }
                    .buttonStyle(ClawdButtonStyle()).accessibilityLabel("关闭产物预览")
            }
            Group {
                if let file {
                    if !FileManager.default.fileExists(atPath:file.url.path) { Text("文件已被移动或删除").font(ClawdTypography.font(m.font)) }
                    else if let text, ["html","htm"].contains(file.fileExtension) { LocalHTMLPreview(html:text,baseURL:file.url.deletingLastPathComponent()) }
                    else if let image { ClawdArtifactImage(image:image) }
                    else if let text, ["md","markdown"].contains(file.fileExtension) { ClawdArtifactMarkdown(text:text,font:m.font) }
                    else if let text { ClawdArtifactText(text:text,font:m.font) }
                    else if file.isText { Text(InterfaceLanguage.text(loaded ? "此文件需要使用默认应用打开":"正在读取…",locale:model.locale)).font(ClawdTypography.font(m.smallFont,small:true)) }
                    else { SystemFilePreview(url:file.url) }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(ClawdChrome.faceShade).clipShape(ClawdBubbleShape(tailX:0,showsTail:false,corner:4))
                .overlay(ClawdBubbleShape(tailX:0,showsTail:false,corner:4).stroke(ClawdChrome.line,lineWidth:0.5))
            HStack(spacing:7*m.scale) {
                if model.artifacts.count > 1 {
                    ClawdButton { model.artifactIndex = (model.artifactIndex+model.artifacts.count-1)%model.artifacts.count } label: {
                        ClawdSymbol(kind:.back).frame(width:10*m.scale,height:10*m.scale).padding(3*m.scale)
                    }.accessibilityLabel("上一个文件")
                    Text("\(model.artifactIndex+1)/\(model.artifacts.count)").font(ClawdTypography.font(m.smallFont,small:true))
                    ClawdButton { model.artifactIndex = (model.artifactIndex+1)%model.artifacts.count } label: {
                        ClawdSymbol(kind:.reply).frame(width:10*m.scale,height:10*m.scale).padding(3*m.scale)
                    }.accessibilityLabel("下一个文件")
                }
                Spacer(minLength:0)
                if let file {
                    if image != nil { ClawdButton("保存图片") { file.saveCopy() } }
                    ClawdButton("访达") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                    ClawdButton("打开文件") { NSWorkspace.shared.open(file.url) }
                }
            }.font(ClawdTypography.font(m.smallFont,small:true)).buttonStyle(ClawdButtonStyle()).foregroundStyle(ClawdChrome.secondary)
        }.task(id:file?.revision) {
            text=nil;image=nil;loaded=false
            guard let file else { loaded=true;return }
            if ["png","jpg","jpeg","gif","webp","heic","tif","tiff","svg"].contains(file.fileExtension), file.byteCount <= 20*1024*1024 { image=NSImage(contentsOf:file.url) }
            else if file.isText { text=await FileTextContents.read(file)?.text }
            guard !Task.isCancelled else { return };loaded=true
        }
    }
}

private struct ClawdArtifactImage: NSViewRepresentable {
    let image:NSImage
    func makeNSView(context:Context) -> NSImageView {
        let view=NSImageView();view.imageScaling = .scaleProportionallyUpOrDown;view.animates=true;return view
    }
    func updateNSView(_ view:NSImageView,context:Context) { view.image=image }
}

private struct ClawdArtifactMarkdown: View {
    let text:String
    let font:CGFloat
    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:5) {
                ForEach(Array(text.components(separatedBy:"\n").enumerated()),id:\.offset) { _,line in
                    if line.isEmpty { Color.clear.frame(height:4) }
                    else {
                        let heading=line.hasPrefix("#")
                        let clean=heading ? String(line.drop(while:{ $0 == "#" || $0 == " " })) : line
                        Text((try? AttributedString(markdown:clean,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))) ?? AttributedString(clean))
                            .font(ClawdTypography.font(font+(heading ? 2 : 0)))
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }.textSelection(.enabled).padding(8)
        }
    }
}

private struct ClawdArtifactText: NSViewRepresentable {
    let text: String
    let font: CGFloat
    func makeNSView(context:Context) -> NSScrollView {
        let scroll=NSScrollView();scroll.hasVerticalScroller=true;scroll.drawsBackground=false
        let view=NSTextView();view.isEditable=false;view.isSelectable=true;view.isRichText=false;view.drawsBackground=false
        view.isVerticallyResizable=true;view.isHorizontallyResizable=false;view.autoresizingMask=[.width]
        view.textContainer?.widthTracksTextView=true;view.textContainerInset=NSSize(width:7,height:7)
        scroll.documentView=view;return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        guard let view=scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string=text }
        view.font=NSFont.monospacedSystemFont(ofSize:font,weight:.regular);view.textColor=NSColor(ClawdChrome.ink)
    }
}

