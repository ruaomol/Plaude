import Darwin
import Foundation
import AppKit
import ImageIO

/// Filesystem attestation, not model-generated paths or prose.
package struct CuetJobArtifact: Codable, Equatable, Identifiable, Sendable {
    package let relativePath: String
    let device: String
    let inode: String
    let byteCount: Int
    let modified: String
    package var id: String { relativePath }
    var ext: String { (relativePath as NSString).pathExtension.lowercased() }
    var isHTML: Bool { ["html", "htm"].contains(ext) }
    var isImage: Bool { ["png", "jpg", "jpeg", "gif", "webp", "tiff", "heic"].contains(ext) }
    var previewable: Bool { isHTML || isImage }

    var components: [String]? {
        let names = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...16).contains(names.count), relativePath.utf8.count <= 768, !relativePath.utf8.contains(0),
              !relativePath.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              names.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && $0.utf8.count <= 255 }) else { return nil }
        return names
    }

    init(path: String, info: stat) {
        relativePath = path
        device = String(info.st_dev)
        inode = String(info.st_ino)
        byteCount = Int(info.st_size)
        modified = "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
    }
}

package enum CuetJobArtifactAccess {
    case unavailable, revealed
    case image(NSImage)
    case html(CuetJobHTML)
}

package struct CuetJobHTML {
    struct Asset {
        let data: Data
        let mime: String
    }
    let entry: String
    let files: [String: Asset]
    static let policy = "default-src 'none'; script-src 'none'; style-src 'unsafe-inline' cuet-job-artifact:; img-src cuet-job-artifact: data:; base-uri 'none'; object-src 'none'; frame-src 'none'; connect-src 'none'; form-action 'none'"
}

package enum CuetJobArtifacts {
    private static let regular = mode_t(S_IFREG)
    private static let maximumImage = 10 * 1024 * 1024
    private static let maximumHTML = 2 * 1024 * 1024

    package static func inspect(profileDirectory: URL, jobID: String) -> [CuetJobArtifact] {
        guard let descriptor = openJob(profileDirectory, jobID) else { return [] }
        defer { Darwin.close(descriptor) }
        // Foundation may canonicalize the system temporary root (/var ->
        // /private/var) on enumeration. Canonicalize only the admitted root;
        // child paths are opened component-by-component against the directory fd.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &path) == 0 else { return [] }
        let root = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
                  options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { return [] }
        let prefix = root.path + "/"
        var found: [CuetJobArtifact] = []
        for (index, item) in files.enumerated() {
            guard index < 512, let url = item as? URL else { break }
            guard url.path.hasPrefix(prefix) else { continue }
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                files.skipDescendants()
                continue
            }
            let path = String(url.path.dropFirst(prefix.count))
            let probe = CuetJobArtifact(path: path, info: stat())
            guard let entry = withFile(descriptor, artifact: probe, verifyIdentity: false, body: { info, _ in
                CuetJobArtifact(path: path, info: info)
            }) else { continue }
            found.append(entry)
        }
        return Array(found.sorted {
            func priority(_ file: CuetJobArtifact) -> Int {
                if (file.relativePath as NSString).lastPathComponent.lowercased() == "index.html" { return 0 }
                if file.isHTML { return 1 }
                if file.isImage { return 2 }
                return 3
            }
            let a = priority($0), b = priority($1)
            return a == b ? $0.relativePath < $1.relativePath : a < b
        }.prefix(24))
    }

    @MainActor package static func access(_ artifact: CuetJobArtifact, preview: Bool,
        from manifest: [CuetJobArtifact], profileDirectory: URL, jobID: String,
        reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }) -> CuetJobArtifactAccess {
        guard manifest.contains(artifact), let descriptor = openJob(profileDirectory, jobID) else { return .unavailable }
        defer { Darwin.close(descriptor) }

        if !preview {
            guard let root = rootURL(profileDirectory, jobID),
                  let names = artifact.components,
                  withFile(descriptor, artifact: artifact, body: { _, _ in true }) == true else { return .unavailable }
            let url = names.reduce(root) { $0.appendingPathComponent($1) }
            reveal(url)
            return .revealed
        }
        if artifact.isImage {
            guard let bytes = read(descriptor, artifact, max: maximumImage),
                  let image = imageSource(bytes),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1400,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return .unavailable }
            return .image(NSImage(cgImage: thumbnail, size: .zero))
        }
        if artifact.isHTML {
            guard let bytes = read(descriptor, artifact, max: maximumHTML),
                  let html = String(data: bytes, encoding: .utf8) else { return .unavailable }
            let header = "<!doctype html><meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\" content=\"\(CuetJobHTML.policy)\">"
            var files = [artifact.relativePath: CuetJobHTML.Asset(data: Data((header + html).utf8), mime: "text/html")]
            var left = 8 * 1024 * 1024
            for item in manifest.prefix(24) where item != artifact && (item.isImage || item.ext == "css") {
                guard let bytes = read(descriptor, item, max: min(left, 4 * 1024 * 1024)) else { continue }
                let mime: String?
                if item.ext == "css" { mime = String(data: bytes, encoding: .utf8) == nil ? nil : "text/css" }
                else { mime = imageSource(bytes).flatMap(imageMIME) }
                guard let mime else { continue }
                left -= bytes.count
                files[item.relativePath] = .init(data: bytes, mime: mime)
            }
            return .html(.init(entry: artifact.relativePath, files: files))
        }
        return .unavailable
    }

    private static func imageMIME(_ source: CGImageSource) -> String? {
        switch CGImageSourceGetType(source) as String? {
        case "public.png": "image/png"
        case "public.jpeg": "image/jpeg"
        case "com.compuserve.gif": "image/gif"
        case "org.webmproject.webp": "image/webp"
        case "public.tiff": "image/tiff"
        case "public.heic": "image/heic"
        default: nil
        }
    }
    private static func imageSource(_ data: Data) -> CGImageSource? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), imageMIME(source) != nil,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height), width * height <= 32_000_000 else { return nil }
        return source
    }

    private static func rootURL(_ profileDirectory: URL, _ id: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return profileDirectory.appendingPathComponent("CuetProjects", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }

    private static func openJob(_ profileDirectory: URL, _ id: String) -> Int32? {
        guard rootURL(profileDirectory, id) != nil else { return nil }
        let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY
        let base = Darwin.open(profileDirectory.path, flags)
        guard base >= 0 else { return nil }
        defer { Darwin.close(base) }
        let projects = openat(base, "CuetProjects", flags)
        guard projects >= 0 else { return nil }
        defer { Darwin.close(projects) }
        let job = openat(projects, id, flags)
        return job >= 0 ? job : nil
    }

    private static func withFile<T>(_ job: Int32, artifact: CuetJobArtifact, verifyIdentity: Bool = true,
                                    body: (stat, Int32) -> T?) -> T? {
        guard let names = artifact.components, let name = names.last else { return nil }
        var jobInfo = stat()
        guard fstat(job, &jobInfo) == 0 else { return nil }
        var parent = dup(job)
        guard parent >= 0 else { return nil }
        defer { Darwin.close(parent) }
        for name in names.dropLast() {
            let child = openat(parent, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY)
            guard child >= 0 else { return nil }
            Darwin.close(parent)
            parent = child
        }
        let fd = openat(parent, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == regular,
              info.st_dev == jobInfo.st_dev, info.st_nlink == 1, info.st_size >= 0,
              !verifyIdentity || CuetJobArtifact(path: artifact.relativePath, info: info) == artifact else { return nil }
        return body(info, fd)
    }

    private static func read(_ job: Int32, _ file: CuetJobArtifact, max: Int) -> Data? {
        withFile(job, artifact: file) { info, fd in
            guard file.byteCount >= 0, file.byteCount <= max else { return nil }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            guard let bytes = try? handle.read(upToCount: max + 1), bytes.count == file.byteCount else { return nil }
            var after = stat()
            guard fstat(fd, &after) == 0, after.st_nlink == 1,
                  CuetJobArtifact(path: file.relativePath, info: after) == file else { return nil }
            return bytes
        }
    }
}
