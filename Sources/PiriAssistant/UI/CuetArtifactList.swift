import AppKit
import SwiftUI
import WebKit

/// Shared by the Cuet handoff and its matching Duet task. The host—not the
/// file list—authorizes each click and supplies only verified preview bytes.
package struct CuetArtifactList: View {
    let artifacts: [CuetJobArtifact]
    let access: (CuetJobArtifact, Bool) -> CuetJobArtifactAccess

    @Environment(\.colorScheme) private var scheme
    @ViewState private var expanded = false
    @ViewState private var active: CuetJobArtifact?
    @ViewState private var preview: CuetJobArtifactAccess?
    @ViewState private var unavailable: String?

    package init(artifacts: [CuetJobArtifact], access: @escaping (CuetJobArtifact, Bool) -> CuetJobArtifactAccess) {
        self.artifacts = artifacts
        self.access = access
    }

    package var body: some View {
        let palette = CuetPalette.resolve(isDark: scheme == .dark)
        if !artifacts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    expanded.toggle()
                    if !expanded { clear() }
                } label: {
                    Label("本地产物 · \(artifacts.count)", systemImage: expanded ? "chevron.down" : "chevron.right")
                        .font(CuetFont.sans(12, weight: .medium)).foregroundStyle(palette.inkSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("cuet.artifacts.files")
                if expanded {
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(artifacts) { file in
                                HStack(spacing: 8) {
                                    Image(systemName: file.isImage ? "photo" : file.isHTML ? "chevron.left.forwardslash.chevron.right" : "doc")
                                        .foregroundStyle(palette.inkMuted).accessibilityHidden(true)
                                    Text(file.relativePath).lineLimit(1).truncationMode(.middle).foregroundStyle(palette.ink)
                                    Spacer(minLength: 4)
                                    if file.previewable {
                                        Button("预览") { inspect(file, preview: true) }
                                            .help("预览 " + file.relativePath)
                                            .accessibilityIdentifier("cuet.artifact.preview." + file.relativePath)
                                    }
                                    Button { inspect(file, preview: false) } label: { Image(systemName: "folder") }
                                        .help("在访达中显示 " + file.relativePath)
                                        .accessibilityLabel("在访达中显示 " + file.relativePath)
                                        .accessibilityIdentifier("cuet.artifact.reveal." + file.relativePath)
                                }
                                .font(CuetFont.sans(12))
                                .buttonStyle(.plain)
                                .foregroundStyle(palette.inkSecondary)
                                .padding(.vertical, 5)
                            }
                        }
                    }
                    .frame(maxHeight: min(176, CGFloat(artifacts.count) * 26))
                    if let active, let preview {
                        HStack {
                            Text(active.relativePath).lineLimit(1)
                            Spacer()
                            Button("关闭预览") { clear() }.buttonStyle(.plain)
                        }
                        .font(CuetFont.sans(11)).foregroundStyle(palette.inkSecondary)
                        switch preview {
                        case .image(let image):
                            Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 185)
                                .accessibilityLabel(active.relativePath)
                        case .html(let page):
                            CuetStaticArtifactPage(page: page).id(active.id)
                                .frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text("静态预览 · 不运行脚本，不联网").font(CuetFont.sans(11)).foregroundStyle(palette.inkMuted)
                        default: EmptyView()
                        }
                    }
                    if let unavailable {
                        Text(unavailable)
                            .font(CuetFont.sans(11)).foregroundStyle(palette.danger)
                    }
                }
            }
            .onChange(of: artifacts) { _, _ in clear() }
        }
    }

    private func inspect(_ file: CuetJobArtifact, preview: Bool) {
        clear()
        switch access(file, preview) {
        case .revealed: break
        case .unavailable:
            unavailable = preview ? "文件已变更、不在任务范围内，或不支持预览。" : "文件已变更，无法定位原产物。"
        case let content:
            active = file
            self.preview = content
        }
    }

    private func clear() {
        preview = nil
        unavailable = nil
        active = nil
    }
}

/// No network or real files are visible to WebKit. The handler serves a
/// materialized, bounded set of bytes from the verified task manifest.
struct CuetStaticArtifactPage: NSViewRepresentable {
    let page: CuetJobHTML
    func makeCoordinator() -> Coordinator { Coordinator(page: page) }
    func makeNSView(context: Context) -> WKWebView { Self.makeWebView(context.coordinator) }
    static func makeWebView(_ coordinator: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.setURLSchemeHandler(coordinator, forURLScheme: "cuet-job-artifact")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = coordinator
        coordinator.start(web)
        return web
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
        let page: CuetJobHTML
        private var initial: URL?
        // Default deny, only the in-memory scheme is ever loadable.
        static let rules = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^cuet-job-artifact://preview/"},"action":{"type":"ignore-previous-rules"}}]
        """
        init(page: CuetJobHTML) { self.page = page }
        func start(_ web: WKWebView) {
            var components = URLComponents()
            components.scheme = "cuet-job-artifact"
            components.host = "preview"
            components.path = "/" + page.entry
            guard let url = components.url else { return }
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "cuet-job-artifacts-offline-v1",
                                                                      encodedContentRuleList: Self.rules) { [weak self, weak web] rules, _ in
                guard let self, let web, let rules else { return }
                web.configuration.userContentController.add(rules)
                self.initial = url
                web.load(URLRequest(url: url))
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let initial, action.request.url == initial,
                  action.targetFrame?.isMainFrame == true else { decisionHandler(.cancel); return }
            self.initial = nil
            decisionHandler(.allow)
        }
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let url = task.request.url, url.scheme == "cuet-job-artifact", url.host == "preview",
                  url.user == nil, url.password == nil, url.port == nil,
                  let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path, path.hasPrefix("/"),
                  let file = page.files[String(path.dropFirst())],
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                    "Content-Type": file.mime, "Content-Security-Policy": CuetJobHTML.policy,
                    "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer"
                  ]) else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
            task.didReceive(response)
            task.didReceive(file.data)
            task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}
