import Foundation

@main struct LinkPreviewChecks {
    static func main() async throws {
        let url = URL(string: "https://example.com/repo/readme")!
        let metadata = LinkPreviewMetadata(html: """
        <HTML><HEAD>
        <!-- <meta property="og:title" content="comment"> -->
        <script>const injected = '<meta property="og:title" content="script">';</script>
        <title>Fallback title</title>
        <meta content='Project &amp; friends &#x1F431;' property='og:title'>
        <meta name=description content='Fallback description'>
        <meta property="og:description" content="A tiny companion &quot;for everyone&quot;.">
        <base href="/assets/">
        <meta property="og:image" content="card.png?size=2&amp;v=1">
        <link href="/favicon.png" rel="shortcut icon">
        </HEAD><body>Document</body></HTML>
        """, url: url)
        precondition(metadata.title == "Project & friends 🐱", metadata.title)
        precondition(metadata.description == "A tiny companion \"for everyone\".", metadata.description)
        precondition(metadata.imageURL?.absoluteString == "https://example.com/assets/card.png?size=2&v=1")
        precondition(metadata.iconURL?.absoluteString == "https://example.com/favicon.png")
        let fallback = LinkPreviewMetadata(html: "<title> A\n page </title><meta name='twitter:image' content='//cdn.example.com/card.png'>", url: url)
        precondition(fallback.title == "A page")
        precondition(fallback.imageURL?.absoluteString == "https://cdn.example.com/card.png")
        precondition(fallback.iconURL?.absoluteString == "https://example.com/favicon.ico")
        for unsafe in ["file:///etc/passwd", "javascript:alert(1)", "https://user:pass@example.com", "data:text/plain,test", "#section"] {
            precondition(LinkPreviewMetadata.webpageURL(unsafe) == nil, unsafe)
        }
        precondition(LinkPreviewMetadata.webpageURL("https://example.com/a#b")?.absoluteString == "https://example.com/a")
        print("Link preview metadata and URL checks passed")
        if CommandLine.arguments.contains("--network") {
            let loader = LinkPreviewLoader()
            let result = await loader.load("https://github.com/Pal-AI-Lab/Coopanion")
            let text = result.filter { $0.key != "image" && $0.key != "icon" }
            precondition(result["title"]?.contains("Coopanion") == true, "Missing live GitHub title: \(text)")
            print("Live GitHub metadata passed; preview image: \(result["image"] != nil), icon: \(result["icon"] != nil)")
            try JSONSerialization.data(withJSONObject: result).write(to: URL(fileURLWithPath: ".build/link-preview-live.json"))
        }
    }
}
