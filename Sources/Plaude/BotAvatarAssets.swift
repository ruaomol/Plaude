import PiKit
import Foundation
import WebKit

/// The inline Bot documents can load the packaged character images.
@MainActor final class BotAvatarAssets: NSObject, WKURLSchemeHandler {
    private static let scheme = "plaude-chat"
    private static let shared = BotAvatarAssets()

    private let base: URL = {
        let folder = "ChatReference/bot-clawd"
        let project = PlaudeEdition.resourceRoot
        let bundled = Bundle.main.resourceURL?.appendingPathComponent(folder)
        let root = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            ?? project.appendingPathComponent(".build").appendingPathComponent(folder)
        return root.standardizedFileURL.resolvingSymlinksInPath()
    }()
    private let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    static func install(on config: WKWebViewConfiguration) {
        config.setURLSchemeHandler(shared, forURLScheme: scheme)
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard task.request.httpMethod == "GET",
              let url = task.request.url, url.scheme == Self.scheme, url.host == "reference" else {
            task.didFailWithError(URLError(.unsupportedURL))
            return
        }
        let components = url.pathComponents
        guard components.count == 4, components[1] == "bot-clawd", ["tex", "thumbs"].contains(components[2]),
              let filename = components.last, filename.utf8.count <= 64, filename.hasSuffix(".png"),
              filename.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              url.absoluteString == "\(Self.scheme)://reference/bot-clawd/\(components[2])/\(filename)" else {
            task.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }
        let key = url.path as NSString
        let bytes: Data
        if let cached = cache.object(forKey: key) {
            bytes = cached as Data
        } else {
            let file = base.appendingPathComponent(components[2]).appendingPathComponent(filename)
            guard file.path == file.resolvingSymlinksInPath().path,
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, (values.fileSize ?? .max) <= 512 * 1024,
                  let data = try? Data(contentsOf: file) else {
                task.didFailWithError(URLError(.fileDoesNotExist))
                return
            }
            cache.setObject(data as NSData, forKey: key, cost: data.count)
            bytes = data
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "image/png", "Access-Control-Allow-Origin": "*"])!
        task.didReceive(response)
        task.didReceive(bytes)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
