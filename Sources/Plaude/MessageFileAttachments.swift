import SwiftUI
import AppKit
import PiKit

struct MessageFileAttachments: View {
    let content: [JSON]
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ForEach(Array(content.enumerated()), id: \.offset) { _, block in
                    if let url = URL(string: block["uri"].string.isEmpty ? block["resource"]["uri"].string : block["uri"].string), let file = LocalArtifact(url: url) {
                        AttachmentTile(file: file)
                    } else if block["type"].string == "image", let data = Data(base64Encoded: block["data"].string), let image = NSImage(data: data) {
                        Image(nsImage: image).resizable().scaledToFit().frame(width: 112, height: 112).clipShape(RoundedRectangle(cornerRadius: 11))
                    } else {
                        Label(block["name"].string.isEmpty ? "Attached resource" : block["name"].string, systemImage: "doc").font(Theme.sans( 12)).padding(14)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 0.7))
                    }
                }
            }
        }.scrollIndicators(.hidden).frame(maxWidth: 400, alignment: .trailing)
    }
}
