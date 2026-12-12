import SwiftUI
import AppKit
import ImageIO
import PiKit

extension AppStore {
    func presentAttachment(_ file:LocalArtifact,related:[LocalArtifact]?=nil) {
        let drafts=attachments.compactMap { LocalArtifact(url:$0.url) }
        let candidates=related ?? (drafts.contains(where:{$0.id == file.id}) ? drafts:[file])
        var seen=Set<String>()
        attachmentPreviewImages=candidates.filter { $0.isImage && seen.insert($0.id).inserted }
        if file.isImage,!attachmentPreviewImages.contains(where:{$0.id == file.id}) { attachmentPreviewImages=[file] }
        attachmentPreview=file
    }
}

/// Read the picture itself. Quick Look can add a document frame or a file icon.
enum AttachmentImageSource {
    static func load(_ file:LocalArtifact,maximum:Int) async->NSImage? {
        await Task.detached(priority:.userInitiated) {
            guard let source=CGImageSourceCreateWithURL(file.url as CFURL,nil) else {
                return file.fileExtension == "svg" ? NSImage(contentsOf:file.url):nil
            }
            guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:maximum,
                    kCGImageSourceShouldCacheImmediately:true
                  ] as CFDictionary) else { return nil }
            return NSImage(cgImage:image,size:NSSize(width:image.width,height:image.height))
        }.value
    }
}

struct AttachmentImageThumbnail:View {
    let file:LocalArtifact
    @ViewState private var image:NSImage?
    var body:some View {
        Group {
            if let image { Image(nsImage:image).resizable().scaledToFit() }
            else { Color.clear }
        }.task(id:file.revision) {
            let loaded=await AttachmentImageSource.load(file,maximum:480)
            if !Task.isCancelled { image=loaded }
        }
    }
}

/// Claude's image viewer is a window-wide dark lightbox, separate from the
/// document dialog: 75vw × 70vh contain, 16px corners, click zoom and drag pan.
struct AttachmentImagePreview:View {
    @EnvironmentObject private var store:AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    let file:LocalArtifact
    let images:[LocalArtifact]
    var dismiss: (() -> Void)? = nil
    @ViewState private var index=0
    @ViewState private var image:NSImage?
    @ViewState private var failed=false
    @ViewState private var zoom=1.0
    @ViewState private var offset=CGSize.zero
    @GestureState private var drag=CGSize.zero
    @FocusState private var focused:Bool
    private var group:[LocalArtifact] { images.isEmpty ? [file]:images }
    private var selected:LocalArtifact { group[min(index,group.count-1)] }
    private var motion:Animation? { reduced ? nil:.easeOut(duration:0.24) }
    var body:some View {
        GeometryReader { geometry in
            let size=geometry.size
            ZStack {
                Color.black.opacity(0.8).contentShape(Rectangle()).onTapGesture {
                    if zoom>1 { resetZoom() } else { close() }
                }
                if let image {
                    let fitted=AttachmentImageLayout.fit(image.size,in:size)
                    Image(nsImage:image).resizable().interpolation(.high)
                        .frame(width:fitted.width,height:fitted.height)
                        .clipShape(RoundedRectangle(cornerRadius:16))
                        .scaleEffect(zoom).offset(bounded(offset+drag,fitted:fitted,viewport:size))
                        .onTapGesture { withAnimation(motion) { zoom=zoom>1 ? 1:max(2,image.size.width/max(1,fitted.width));offset = .zero };updateCursor() }
                        .gesture(DragGesture(minimumDistance:3).updating($drag) { value,state,_ in
                            if zoom>1 { state=value.translation }
                        }.onEnded { value in
                            if zoom>1 { offset=bounded(offset+value.translation,fitted:fitted,viewport:size) }
                        })
                        .onHover { inside in if inside { updateCursor() } else { NSCursor.arrow.set() } }
                        .accessibilityLabel(selected.name).accessibilityAddTraits(.isButton)
                        .accessibilityValue(zoom>1 ? InterfaceLanguage.text("已放大"):InterfaceLanguage.text("适合窗口"))
                        .accessibilityAction { withAnimation(motion) { zoom=zoom>1 ? 1:2;offset = .zero } }
                        .transition(.opacity)
                } else if failed {
                    Text(InterfaceLanguage.text("无法读取图片。")).font(Theme.sans(14)).foregroundStyle(.white.opacity(0.8))
                } else { ProgressView().controlSize(.small).colorScheme(.dark) }
                VStack {
                    HStack {
                        Spacer()
                        lightboxButton("X",label:"关闭图片预览",action:close)
                    }.padding(16)
                    Spacer()
                    HStack {
                        Text(selected.name).font(Theme.sans(13)).foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth:size.width*0.4,alignment:.leading)
                        Spacer()
                    }.padding(.horizontal,24).frame(height:56).padding(.bottom,24)
                }.allowsHitTesting(true)
                if group.count>1 {
                    VStack {
                        Spacer()
                        HStack(spacing:4) {
                            lightboxButton("CaretLeft",label:"上一张图片",disabled:index==0) { move(-1) }
                            Text("\(index+1) / \(group.count)").font(Theme.sans(13)).monospacedDigit()
                                .foregroundStyle(.white.opacity(0.8)).padding(.horizontal,8).accessibilityLabel("\(index+1) / \(group.count)")
                            lightboxButton("CaretRight",label:"下一张图片",disabled:index==group.count-1) { move(1) }
                        }.frame(height:56).padding(.bottom,24)
                    }
                }
            }.frame(width:size.width,height:size.height).clipped()
                .focusable().focused($focused).focusEffectDisabled()
                .onMoveCommand { direction in if direction == .left { move(-1) } else if direction == .right { move(1) } }
                .onExitCommand(perform:close)
                .task(id:selected.revision) {
                    image=nil;failed=false;zoom=1;offset = .zero
                    let loaded=await AttachmentImageSource.load(selected,maximum:8192)
                    guard !Task.isCancelled else { return }
                    image=loaded;failed=loaded == nil;focused=true
                }
                .onAppear { index=group.firstIndex(where:{$0.id == file.id}) ?? 0;focused=true }
                .onDisappear { NSCursor.arrow.set();store.composerFocusRevision += 1 }
                .accessibilityElement(children:.contain).accessibilityLabel(InterfaceLanguage.text("图片预览"))
        }
    }
    private func close() { if let dismiss { dismiss() } else { store.attachmentPreview=nil } }
    private func resetZoom() { withAnimation(motion) { zoom=1;offset = .zero };updateCursor() }
    private func updateCursor() {
        if #available(macOS 15.0,*) { (zoom>1 ? NSCursor.zoomOut:NSCursor.zoomIn).set() }
        else { NSCursor.pointingHand.set() }
    }
    private func move(_ delta:Int) {
        let next=index+delta
        guard group.indices.contains(next) else { return }
        withAnimation(motion) { index=next;zoom=1;offset = .zero }
    }
    private func bounded(_ proposed:CGSize,fitted:CGSize,viewport:CGSize)->CGSize {
        AttachmentImageLayout.pan(proposed,image:fitted,zoom:zoom,viewport:viewport)
    }
    private func lightboxButton(_ icon:String,label:String,disabled:Bool=false,action:@escaping()->Void)->some View {
        Button(action:action) { CDSIcon(symbol:icon,size:18).frame(width:32,height:32) }
            .buttonStyle(ImagePreviewButtonStyle()).foregroundStyle(.white.opacity(disabled ? 0.3:0.75))
            .disabled(disabled).help(InterfaceLanguage.text(label)).accessibilityLabel(InterfaceLanguage.text(label))
    }
}

enum AttachmentImageLayout {
    static func fit(_ image:CGSize,in viewport:CGSize)->CGSize {
        let scale=min(1,min(viewport.width*0.75/max(1,image.width),viewport.height*0.7/max(1,image.height)))
        return CGSize(width:image.width*scale,height:image.height*scale)
    }
    static func pan(_ offset:CGSize,image:CGSize,zoom:Double,viewport:CGSize)->CGSize {
        let x=max(0,(image.width*zoom-viewport.width)/2),y=max(0,(image.height*zoom-viewport.height)/2)
        return CGSize(width:min(x,max(-x,offset.width)),height:min(y,max(-y,offset.height)))
    }
}

private struct ImagePreviewButtonStyle:ButtonStyle {
    @ViewState private var hovered=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label.background(.white.opacity(hovered || configuration.isPressed ? 0.1:0),in:Circle())
            .onHover { hovered=$0 }
    }
}

private func + (left:CGSize,right:CGSize)->CGSize { CGSize(width:left.width+right.width,height:left.height+right.height) }
