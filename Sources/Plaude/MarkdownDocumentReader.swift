import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PiKit

/// A reading surface only; it does not execute HTML or load remote resources.
struct MarkdownDocumentReader: View {
    let text: String

    var body: some View {
        ScrollView {
            MarkdownView(text: text, document: true)
                .padding(.horizontal, 32).padding(.vertical, 24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  url.host?.isEmpty == false else { return .discarded }
            return .systemAction
        })
        .accessibilityIdentifier("markdown.reader")
    }
}

enum MarkdownDocumentOpening {
    static let type = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
    static func supports(_ url: URL) -> Bool {
        url.isFileURL && ["md", "markdown"].contains(url.pathExtension.lowercased())
    }
    static func file(_ url: URL) -> LocalArtifact? {
        guard supports(url) else { return nil }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        // Accept a user-selected Markdown symlink only when its target is also Markdown.
        guard supports(resolved) else { return nil }
        return LocalArtifact(url: resolved)
    }
}

extension LocalArtifact {
    var isMarkdown: Bool { MarkdownDocumentOpening.supports(url) }
}
