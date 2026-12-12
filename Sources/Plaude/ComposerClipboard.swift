import AppKit
import PiKit
import UniformTypeIdentifiers

extension Attachment {
    static func read(_ url: URL) throws -> Self {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 5 * 1024 * 1024 else { throw RPCError("\(url.lastPathComponent) exceeds the 5 MB attachment limit.") }
        let data = try Data(contentsOf: url), type = UTType(filenameExtension: url.pathExtension)
        let block: JSON
        if type?.conforms(to: .image) == true, let mime = type?.preferredMIMEType, ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mime) {
            block = .object(["type": .string("image"), "mimeType": .string(mime), "data": .string(data.base64EncodedString())])
        } else if let text = String(data: data, encoding: .utf8), !data.contains(0), size <= 512 * 1024 {
            block = .object(["type": .string("resource"), "resource": .object(["uri": .string(url.absoluteString), "mimeType": .string(type?.preferredMIMEType ?? "text/plain"), "text": .string(text)])])
        } else { throw RPCError("\(url.lastPathComponent): attach UTF-8 text up to 512 KB, or PNG/JPEG/GIF/WebP up to 5 MB.") }
        return .init(url: url, block: block)
    }
}

/// Screenshot paste uses the existing attachment preview and ACP image block.
/// Prefer a real file URL over Finder's thumbnail; prefer PNG over TIFF for
/// screenshots, preserving their original pixel dimensions.
enum ComposerClipboard {
    static func files(from board:NSPasteboard,directory:URL) throws->[URL]? {
        let files=(board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? []
        if !files.isEmpty { return files }
        let png:Data
        if let data=board.data(forType:.png) { png=data }
        else if let tiff=board.data(forType:.tiff),let bitmap=NSBitmapImageRep(data:tiff),let data=bitmap.representation(using:.png,properties:[:]) { png=data }
        else { return nil }
        guard NSBitmapImageRep(data:png) != nil else { throw RPCError("剪贴板中的图片无法读取。") }
        guard png.count<=5*1024*1024 else { throw RPCError("截图超过 5 MB，请缩小图片后再粘贴。") }
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let file=directory.appendingPathComponent("Screenshot-"+UUID().uuidString+".png")
        try png.write(to:file,options:.atomic)
        return [file]
    }
}
