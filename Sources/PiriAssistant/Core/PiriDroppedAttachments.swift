import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Reads the file or image explicitly dropped into the draft. Raw documents stay on the Mac.
@MainActor
enum PiriDroppedAttachments {
    static let types: [UTType] = [.fileURL, .image]

    nonisolated private static let imageLimit = 32 * 1024 * 1024
    nonisolated private static let pdfLimit = 32 * 1024 * 1024
    nonisolated private static let textFileLimit = 2 * 1024 * 1024
    nonisolated private static let maximumImageDimension = 1800
    nonisolated private static let maximumPDFPages = 40

    typealias Completion = @MainActor (Result<PiriGestureAttachment, Error>) -> Void

    /// Call from the drop handler itself while the provider's access is valid.
    @discardableResult
    static func beginLoad(from providers: [NSItemProvider], completion: @escaping Completion) -> Progress? {
        guard let provider = providers.first else {
            completion(.failure(Rejection.unreadable))
            return nil
        }
        guard providers.count == 1 else {
            completion(.failure(Rejection.multiple))
            return nil
        }
        let progress = Progress(totalUnitCount: 1)

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let item = item as? URL {
                    url = item
                } else if let string = item as? String {
                    url = URL(string: string)
                } else {
                    url = nil
                }

                guard let url, PiriReplyFile.isLocalFileURL(url) else {
                    finish(.failure(Rejection.unreadable), progress: progress, completion: completion)
                    return
                }
                let accessed = url.startAccessingSecurityScopedResource()
                decode(progress: progress, completion: completion, cleanup: {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }) {
                    try readFile(url, manageScope: false)
                }
            }
            return progress
        }

        guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
            completion(.failure(Rejection.unsupported))
            return nil
        }

        let name = PiriGestureAttachment.fileName(provider.suggestedName, fallback: "拖入图片.jpg")
        let type = provider.registeredTypeIdentifiers.first {
            $0 != UTType.image.identifier && UTType($0)?.conforms(to: .image) == true
        }
        let transfer: Progress
        if type == nil, provider.canLoadObject(ofClass: NSImage.self) {
            transfer = provider.loadObject(ofClass: NSImage.self) { object, _ in
                guard let image = object as? NSImage else {
                    finish(.failure(Rejection.corruptImage), progress: progress, completion: completion)
                    return
                }
                decode(progress: progress, completion: completion) {
                    guard let data = image.tiffRepresentation else { throw Rejection.corruptImage }
                    return try imageAttachment(from: data, name: name)
                }
            }
        } else {
            transfer = provider.loadDataRepresentation(forTypeIdentifier: type ?? UTType.image.identifier) { data, _ in
                guard let data, !data.isEmpty else {
                    finish(.failure(Rejection.corruptImage), progress: progress, completion: completion)
                    return
                }
                decode(progress: progress, completion: completion) {
                    try imageAttachment(from: data, name: name)
                }
            }
        }
        progress.cancellationHandler = { transfer.cancel() }
        return progress
    }

    static func loadFirst(from providers: [NSItemProvider]) async throws -> PiriGestureAttachment {
        try Task.checkCancellation()
        let attachment = try await withCheckedThrowingContinuation { continuation in
            beginLoad(from: providers) { continuation.resume(with: $0) }
        }
        try Task.checkCancellation()
        return attachment
    }

    static func load(url: URL) async throws -> PiriGestureAttachment {
        try await readOffMain { try readFile(url) }
    }

    nonisolated static func imageAttachment(from data: Data, name: String,
                                            originalURL: URL? = nil) throws -> PiriGestureAttachment {
        let preview = try jpeg(from: data)
        let imageType = CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap(CGImageSourceGetType)
            .flatMap { UTType($0 as String) } ?? .image
        let file = PiriReplyFile(name: name, type: imageType, byteCount: data.count, preview: preview,
                                 originalURL: originalURL, sourceSnapshot: data)
        return .droppedImage(preview, name: name, file: file)
    }

    nonisolated private static func decode(
        progress: Progress,
        completion: @escaping Completion,
        cleanup: @escaping @Sendable () -> Void = {},
        _ operation: @escaping @Sendable () throws -> PiriGestureAttachment
    ) {
        Task.detached(priority: .userInitiated) {
            defer { cleanup() }
            let result = Result {
                guard !progress.isCancelled else { throw CancellationError() }
                return try operation()
            }
            finish(result, progress: progress, completion: completion)
        }
    }

    nonisolated private static func finish(
        _ result: Result<PiriGestureAttachment, Error>,
        progress: Progress,
        completion: @escaping Completion
    ) {
        Task { @MainActor in
            progress.completedUnitCount = 1
            completion(progress.isCancelled ? .failure(CancellationError()) : result)
        }
    }

    private static func readOffMain(
        _ read: @escaping @Sendable () throws -> PiriGestureAttachment
    ) async throws -> PiriGestureAttachment {
        try Task.checkCancellation()
        let operation = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try read()
        }
        return try await withTaskCancellationHandler {
            let attachment = try await operation.value
            try Task.checkCancellation()
            return attachment
        } onCancel: {
            operation.cancel()
        }
    }

    private enum FileKind {
        case image, pdf, richText, text

        nonisolated var byteLimit: Int {
            switch self {
            case .image: imageLimit
            case .pdf: pdfLimit
            case .richText, .text: textFileLimit
            }
        }

        nonisolated static func resolve(_ url: URL, contentType: UTType?) throws -> FileKind {
            let suffix = url.pathExtension.lowercased()
            // Finder may label source/configuration files as public.data. The
            // extension is a second signal; the decoder still checks the bytes.
            let candidates = [contentType, UTType(filenameExtension: suffix)].compactMap { $0 }
            if candidates.contains(where: { $0.conforms(to: .image) }) { return .image }
            if candidates.contains(where: { $0.conforms(to: .pdf) }) { return .pdf }
            if candidates.contains(where: { $0.conforms(to: .rtf) }) { return .richText }
            if candidates.contains(where: { $0.conforms(to: .text) }) || sourceSuffixes.contains(suffix) { return .text }
            throw Rejection.unsupported
        }

        nonisolated func presentationType(_ contentType: UTType?, for url: URL) -> UTType {
            let family: UTType = switch self {
            case .image: .image
            case .pdf: .pdf
            case .richText: .rtf
            case .text: .text
            }
            return [contentType, UTType(filenameExtension: url.pathExtension)].compactMap { $0 }
                .first(where: { $0.conforms(to: family) }) ?? family
        }

        nonisolated private static let sourceSuffixes: Set<String> = [
            "txt", "text", "md", "markdown", "json", "jsonl", "yaml", "yml", "toml", "xml",
            "csv", "tsv", "log", "ini", "conf", "html", "htm", "swift", "py", "js", "ts", "tsx",
            "jsx", "c", "cpp", "h", "go", "rs", "sh", "sql"
        ]
    }

    nonisolated private static func readFile(_ url: URL, manageScope: Bool = true) throws -> PiriGestureAttachment {
        guard PiriReplyFile.isLocalFileURL(url) else { throw Rejection.unreadable }
        let accessed = manageScope && url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard let metadata = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentTypeKey])
        else { throw Rejection.unreadable }
        if metadata.isDirectory == true { throw Rejection.directory }
        guard metadata.isRegularFile == true else { throw Rejection.unreadable }

        let kind = try FileKind.resolve(url, contentType: metadata.contentType)
        if let size = metadata.fileSize, size > kind.byteLimit { throw Rejection.tooLarge(kind.byteLimit) }

        let data = try readBytes(at: url, limit: kind.byteLimit)
        let name = PiriGestureAttachment.fileName(url.lastPathComponent, fallback: "文档")
        let type = kind.presentationType(metadata.contentType, for: url)
        switch kind {
        case .image:
            return try imageAttachment(from: data, name: name, originalURL: url)
        case .pdf:
            let file = PiriReplyFile(name: name, type: type, byteCount: data.count,
                                     originalURL: url, sourceSnapshot: data)
            return try readPDF(data, file: file)
        case .richText:
            guard let text = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                     documentAttributes: nil).string else {
                throw Rejection.corruptText
            }
            let file = PiriReplyFile(name: name, type: type, byteCount: data.count,
                                     originalURL: url, sourceSnapshot: data)
            return .document(try cleanText(text), name: name, file: file)
        case .text:
            guard let text = plainText(from: data) else { throw Rejection.corruptText }
            let excerpt = try cleanText(text)
            let isHTML = PiriHTMLAttachmentAssets.isHTMLFileExtension(url.pathExtension) || type.conforms(to: .html)
            let file = PiriReplyFile(name: name, type: type, byteCount: data.count,
                                     originalURL: url, sourceSnapshot: data,
                                     htmlAssetSnapshots: isHTML ? PiriHTMLAttachmentAssets.snapshot(html: text, from: url) : [:])
            return .document(excerpt, name: name, file: file)
        }
    }

    nonisolated private static func readBytes(at url: URL, limit: Int) throws -> Data {
        guard let file = try? FileHandle(forReadingFrom: url) else { throw Rejection.unreadable }
        defer { try? file.close() }
        var bytes = Data()
        while bytes.count <= limit {
            try Task.checkCancellation()
            let next: Data?
            do {
                next = try file.read(upToCount: min(64 * 1024, limit + 1 - bytes.count))
            } catch {
                throw Rejection.unreadable
            }
            guard let chunk = next, !chunk.isEmpty else { break }
            bytes.append(chunk)
        }
        guard bytes.count <= limit else { throw Rejection.tooLarge(limit) }
        return bytes
    }

    nonisolated static func plainText(from data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE, 0x00, 0x00]) || data.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            return String(data: data, encoding: .utf32)
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf8)
    }

    nonisolated private static func cleanText(_ text: String) throws -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !normalized.isEmpty else { throw Rejection.emptyDocument }
        guard !normalized.unicodeScalars.contains(where: { $0.value == 0 }) else { throw Rejection.corruptText }
        return PiriGestureAttachment.boundedText(normalized)
    }

    nonisolated private static func readPDF(_ data: Data, file: PiriReplyFile) throws -> PiriGestureAttachment {
        guard let document = PDFDocument(data: data), document.pageCount > 0, !document.isLocked else {
            throw Rejection.corruptPDF
        }

        let inspectedPages = min(document.pageCount, maximumPDFPages)
        var pages: [String] = []
        var characterCount = 0
        for index in 0..<inspectedPages {
            try Task.checkCancellation()
            guard let text = document.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            let labelled = "[第 \(index + 1) 页]\n" + text
            let remainder = max(1, PiriGestureAttachment.textLimit + 1 - characterCount)
            let excerpt = String(labelled.prefix(remainder))
            pages.append(excerpt)
            characterCount += excerpt.count + 2
            if characterCount > PiriGestureAttachment.textLimit { break }
        }
        if pages.isEmpty {
            guard let page = document.page(at: 0)?.pageRef else { throw Rejection.corruptPDF }
            let imageName = String(file.name.prefix(100)) + "（仅第 1 页）"
            let preview = try rasterize(page)
            let scannedFile = PiriReplyFile(name: file.name, type: .pdf, byteCount: file.byteCount, preview: preview,
                                           previewsFirstPage: true, originalURL: file.originalURL,
                                           sourceSnapshot: file.sourceSnapshot)
            return .droppedImage(preview, name: imageName, file: scannedFile)
        }

        let joined = pages.joined(separator: "\n\n")
        let excerpt = PiriGestureAttachment.boundedText(joined)
        if document.pageCount > inspectedPages, excerpt == joined {
            return .document(PiriGestureAttachment.boundedText(excerpt + "\n[已读取前 \(inspectedPages) 页]"),
                             name: file.name, file: file)
        }
        return .document(excerpt, name: file.name, file: file)
    }

    nonisolated private static func rasterize(_ page: CGPDFPage) throws -> Data {
        let bounds = page.getBoxRect(.cropBox)
        guard bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else {
            throw Rejection.corruptPDF
        }
        let swapped = abs(page.rotationAngle % 180) == 90
        let logicalPage = CGRect(x: 0, y: 0,
                                 width: swapped ? bounds.height : bounds.width,
                                 height: swapped ? bounds.width : bounds.height)
        let scale = CGFloat(maximumImageDimension) / max(bounds.width, bounds.height)
        guard scale.isFinite, scale > 0 else { throw Rejection.corruptPDF }
        let width = max(1, Int((logicalPage.width * scale).rounded()))
        let height = max(1, Int((logicalPage.height * scale).rounded()))
        guard let context = whiteCanvas(width: width, height: height) else { throw Rejection.corruptPDF }
        // The PDF transform can center a small page in a larger rect without
        // enlarging it. Fit the logical page first, then scale to raster pixels.
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: logicalPage, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        return try encodeJPEG(context)
    }

    nonisolated private static func jpeg(from data: Data) throws -> Data {
        guard data.count <= imageLimit else { throw Rejection.tooLarge(imageLimit) }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumImageDimension
              ] as CFDictionary),
              let context = whiteCanvas(width: thumbnail.width, height: thumbnail.height) else {
            throw Rejection.corruptImage
        }
        context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: thumbnail.width, height: thumbnail.height))
        return try encodeJPEG(context)
    }

    nonisolated private static func whiteCanvas(width: Int, height: Int) -> CGContext? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    nonisolated private static func encodeJPEG(_ context: CGContext) throws -> Data {
        let result = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Rejection.corruptImage }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Rejection.corruptImage }
        return result as Data
    }

    private enum Rejection: LocalizedError {
        case multiple, unreadable, directory, unsupported, tooLarge(Int)
        case corruptImage, corruptText, emptyDocument, corruptPDF

        var errorDescription: String? {
            switch self {
            case .multiple: "一次只能拖入一个文件或一张图片。"
            case .unreadable: "无法读取拖入的文件。"
            case .directory: "请拖入单个文件，文件夹无法作为附件。"
            case .unsupported: "支持图片、PDF、RTF 和纯文本文件。"
            case .tooLarge(let bytes): "文件过大，上限为 \(bytes / (1024 * 1024)) MB。"
            case .corruptImage: "无法读取拖入的图片。"
            case .corruptText: "无法解码此文本文件，请使用 UTF-8 或带字节顺序标记的 Unicode 编码。"
            case .emptyDocument: "此文档没有可读取的文字。"
            case .corruptPDF: "无法读取此 PDF，文件可能已加密或损坏。"
            }
        }
    }
}
