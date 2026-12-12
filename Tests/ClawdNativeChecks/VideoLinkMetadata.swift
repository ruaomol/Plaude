import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import Plaude

@main struct VideoLinkMetadataChecks {
    @MainActor static func main() async {
        testClassification()
        testCoverBoundaries()
        await testNativeRequests()
        if CommandLine.arguments.contains("--live-bilibili") {
            await checkLive(.bilibili, VideoLinkFixture.bilibiliURL)
            await checkLive(.bilibili, "https://b23.tv/\(VideoLinkFixture.bv)")
        }
        if CommandLine.arguments.contains("--live-youtube") {
            await checkLive(.youtube, "https://www.youtube.com/watch?v=jNQXAC9IVRw")
        }
        print("PASS: video targets, exact transcript ranges, scoped raster previews, cache deduplication, and denied network destinations")
    }

    private static func link(_ value: String) -> VideoLink {
        VideoLink(url: URL(string: value)!)!
    }

    private static func testClassification() {
        let bili = VideoLinkFixture.bilibiliURL
        let alias = "http://m.bilibili.com/video/\(VideoLinkFixture.bv)?p=2#t=5"
        let youtube = "https://youtu.be/\(VideoLinkFixture.youtubeID)"
        let file = "https://example.org/shot.MP4?version=2"
        let draft = "🎬 看（\(bili)），还有 \(alias))。再看 \(youtube) 和 \(file)；保留 https://example.org/page。"
        let result = VideoLink.inText(draft)
        precondition(result.map(\.provider) == [.bilibili, .youtube, .file], "Mixed prose lost a video or added a webpage card")
        precondition(result[0].url.absoluteString == bili, "The first equivalent link must retain its destination")
        let strings = result[0].ranges(in: draft).map { (draft as NSString).substring(with: $0) }
        precondition(strings == [bili, alias], "UTF-16 source ranges must omit wrapper punctuation and retain URL parameters")
        precondition(result[0].ranges(in: "修改后的 \(youtube)").isEmpty, "An edited message inherited a removed URL")

        precondition(link("https://www.bilibili.com/video/av444695387").target == .bilibiliAV("444695387"))
        precondition(link("https://b23.tv/SafE").target == .bilibiliShort("SafE"))
        for format in [
            "https://www.youtube.com/watch?v=\(VideoLinkFixture.youtubeID)",
            "https://www.youtube.com/shorts/\(VideoLinkFixture.youtubeID)",
            "https://m.youtube.com/live/\(VideoLinkFixture.youtubeID)",
            "https://youtube.com/embed/\(VideoLinkFixture.youtubeID)"
        ] {
            precondition(link(format).id == link(youtube).id, "YouTube aliases should deduplicate by validated video ID")
        }
        for invalid in [
            "https://www.bilibili.com",
            "https://www.bilibili.com.evil.invalid/video/\(VideoLinkFixture.bv)",
            "https://user@www.bilibili.com/video/\(VideoLinkFixture.bv)",
            "https://www.bilibili.com:443/video/\(VideoLinkFixture.bv)",
            "https://www.bilibili.com/video/BVwrong",
            "https://www.bilibili.com/read/\(VideoLinkFixture.bv)",
            "https://youtu.be/too-short",
            "https://b23.tv/two/routes",
            "file:///Users/example/clip.mp4"
        ] {
            precondition(VideoLink.inText(invalid).isEmpty, "Invalid video detected: \(invalid)")
        }
        let overBudget = (1...8).map { "https://example.org/shot\($0).mp4" }.joined(separator: " ")
        precondition(VideoLink.inText(overBudget).count == 4)
        precondition(VideoLink.inText("普通消息与中文输入").isEmpty)
    }

    private static func testCoverBoundaries() {
        let photo = "http://i1.hdslb.com/bfs/archive/cover.png?ignored=yes#frame"
        precondition(VideoLinkPreviewLoader.coverURL(photo, provider: .bilibili)?.absoluteString == VideoLinkFixture.biliCover)
        for invalid in [
            "https://i1.hdslb.com.evil.invalid/bfs/archive/cover.png",
            "https://other.invalid/hdslb.com/bfs/archive/cover.png",
            "https://i1.hdslb.com:444/bfs/archive/cover.png",
            "https://name@i1.hdslb.com/bfs/archive/cover.png",
            "https://i1.hdslb.com/cover.png",
            "https://i1.hdslb.com/bfs/%2e%2e/cover.png",
            "file:///bfs/archive/cover.png"
        ] {
            precondition(VideoLinkPreviewLoader.coverURL(invalid, provider: .bilibili) == nil, "Out-of-scope Bilibili cover accepted")
        }
        let youtubeCover = VideoLinkFixture.youtubeCover
        let id = VideoLinkFixture.youtubeID
        precondition(VideoLinkPreviewLoader.coverURL(youtubeCover + "?ignored=yes", provider: .youtube, id: id)?.absoluteString == youtubeCover)
        precondition(VideoLinkPreviewLoader.coverURL(youtubeCover, provider: .youtube, id: "wrong-video") == nil)
        precondition(VideoLinkPreviewLoader.coverURL(youtubeCover, provider: .file) == nil)
    }

    @MainActor private static func testNativeRequests() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [VideoLinkFixture.self]
        let loader = VideoLinkPreviewLoader(configuration: configuration)
        let store = VideoLinkPreviewStore(loader: loader)
        let bili = link(VideoLinkFixture.bilibiliURL)
        let alias = link("https://m.bilibili.com/video/\(VideoLinkFixture.bv)?p=2")
        async let first: Void = store.load(bili)
        async let duplicate: Void = store.load(alias)
        _ = await (first, duplicate)

        let preview = store.preview(for: alias)
        precondition(preview?.title == "真实 标题 🎬" && preview?.detail == "测试作者 · 4:10", "Metadata did not use the native provider fields")
        checkRaster(preview)
        var requests = VideoLinkFixture.requests.snapshot()
        precondition(requests.count == 2 && store.revision == 1, "Equivalent links did not share one metadata and cover load")
        precondition(requests[0].url?.host == "api.bilibili.com" && requests[0].url?.query == "bvid=\(VideoLinkFixture.bv)")
        precondition(requests[0].value(forHTTPHeaderField: "Referer") == "https://www.bilibili.com/")
        precondition(requests[1].url?.absoluteString == VideoLinkFixture.biliCover, "Cover request forwarded user query or used plain HTTP")
        precondition(requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil })
        await store.load(alias)
        precondition(VideoLinkFixture.requests.snapshot().count == 2, "Cache hit made another request")

        let short = await loader.load(link("https://b23.tv/SafE"))
        checkRaster(short)
        precondition(short?.title == preview?.title)
        let rejected = await loader.load(link("https://b23.tv/FaKe"))
        let loop = await loader.load(link("https://b23.tv/LOOP"))
        precondition(rejected == nil && loop == nil, "Short link followed a non-video destination or a redirect loop")
        let other = await loader.load(link("https://www.bilibili.com/video/\(VideoLinkFixture.otherBV)"))
        precondition(other?.title == "Cover unavailable" && other?.thumbnail == nil, "Invalid cover discarded useful title or reached its host")
        let unavailable = await loader.load(link("https://www.bilibili.com/video/\(VideoLinkFixture.unavailableBV)"))
        let oversized = await loader.load(link("https://www.bilibili.com/video/\(VideoLinkFixture.oversizedBV)"))
        let file = await loader.load(link("https://video.invalid/shot.mp4"))
        precondition(unavailable == nil && oversized == nil && file == nil)

        let youtube = await loader.load(link("https://youtu.be/\(VideoLinkFixture.youtubeID)"))
        precondition(youtube?.title == "Test video" && youtube?.detail == "Test channel")
        checkRaster(youtube)
        requests = VideoLinkFixture.requests.snapshot()
        precondition(requests.filter { $0.url?.absoluteString == "https://b23.tv/LOOP" }.count == 1)
        let allowed = ["api.bilibili.com", "i1.hdslb.com", "b23.tv", "www.youtube.com", "i.ytimg.com"]
        precondition(requests.allSatisfy { allowed.contains($0.url?.host ?? "") }, "A provider URL escaped its host boundary")
    }

    private static func checkRaster(_ preview: VideoLinkPreview?) {
        guard let thumbnail = preview?.thumbnail,
              let source = CGImageSourceCreateWithData(thumbnail as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { preconditionFailure("No decodable thumbnail") }
        precondition(UTType.jpeg.identifier == CGImageSourceGetType(source) as String?)
        precondition(max(image.width, image.height) <= 512 && thumbnail.count <= 256 * 1024, "Thumbnail exceeded presentation budget")
    }

    private static func checkLive(_ provider: VideoLink.Provider, _ url: String) async {
        let video = link(url)
        precondition(video.provider == provider)
        let preview = await VideoLinkPreviewLoader().load(video)
        precondition(!(preview?.title.isEmpty ?? true), "Live metadata unavailable for \(provider.rawValue)")
        checkRaster(preview)
        print("PASS: live \(video.url.host ?? provider.rawValue) title and bounded thumbnail")
    }
}

private final class VideoLinkFixture: URLProtocol, @unchecked Sendable {
    static let bv = "BV1cj411X7gY"
    static let otherBV = "BV1xx411c7mX"
    static let unavailableBV = "BV1MW421X7gM"
    static let oversizedBV = "BV1234567890"
    static let youtubeID = "jNQXAC9IVRw"
    static let bilibiliURL = "https://www.bilibili.com/video/\(bv)"
    static let biliCover = "https://i1.hdslb.com/bfs/archive/cover.png"
    static let youtubeCover = "https://i.ytimg.com/vi/\(youtubeID)/hqdefault.jpg"
    static let requests = Requests()

    final class Requests: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [URLRequest] = []

        func append(_ request: URLRequest) { lock.withLock { values.append(request) } }
        func snapshot() -> [URLRequest] { lock.withLock { values } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.append(request)
        guard let url = request.url else { return fail() }
        switch (url.host, url.path) {
        case ("api.bilibili.com", "/x/web-interface/view"):
            respondToBilibili(url.query)
        case ("b23.tv", "/SafE"):
            redirect(to: Self.bilibiliURL + "?share=true")
        case ("b23.tv", "/FaKe"):
            redirect(to: "https://redirect.invalid/video/\(Self.bv)")
        case ("b23.tv", "/LOOP"):
            redirect(to: "/LOOP")
        case ("www.youtube.com", "/oembed"):
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            guard query?.first(where: { $0.name == "url" })?.value == "https://www.youtube.com/watch?v=\(Self.youtubeID)" else { return fail() }
            json(["title": "Test video", "author_name": "Test channel", "thumbnail_url": Self.youtubeCover])
        case ("i1.hdslb.com", "/bfs/archive/cover.png"),
             ("i.ytimg.com", "/vi/\(Self.youtubeID)/hqdefault.jpg"):
            respond(data: Self.raster, mime: "image/png")
        default:
            fail()
        }
    }

    private func respondToBilibili(_ query: String?) {
        switch query {
        case "bvid=\(Self.bv)":
            json(["code": 0, "data": [
                "title": " 真实\u{0000}\n  标题 🎬 ", "owner": ["name": "测试作者"], "duration": 250,
                "pic": "http://i1.hdslb.com/bfs/archive/cover.png?ignored=yes#frame",
                "ugc_season": ["episodes": String(repeating: "x", count: 1_680_000)]
            ]])
        case "bvid=\(Self.otherBV)":
            json(["code": 0, "data": ["title": "Cover unavailable", "pic": "https://cover.invalid/bfs/archive/cover.png"]])
        case "bvid=\(Self.unavailableBV)":
            json(["code": -404, "data": NSNull()])
        case "bvid=\(Self.oversizedBV)":
            respond(mime: "application/json", headers: ["Content-Length": "4194305"])
        default:
            fail()
        }
    }

    private func json(_ object: [String: Any]) {
        respond(data: try! JSONSerialization.data(withJSONObject: object), mime: "application/json")
    }

    private func redirect(to location: String) {
        respond(status: 302, mime: "text/plain", headers: ["Location": location])
    }

    private func respond(status: Int = 200, data: Data = Data(), mime: String, headers: [String: String] = [:]) {
        let fields = ["Content-Type": mime, "Content-Length": String(data.count)].merging(headers) { _, value in value }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }

    private func fail() { client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)) }

    private static let raster: Data = {
        let context = CGContext(data: nil, width: 800, height: 450, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 450))
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        return output as Data
    }()
}
