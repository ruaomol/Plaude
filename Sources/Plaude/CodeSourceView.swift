import SwiftUI

struct CodeSourceView: View {
    let text: String
    var language = ""
    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            HStack(alignment: .top, spacing: 20) {
                Text((1...max(1, text.components(separatedBy: "\n").count)).map(String.init).joined(separator: "\n"))
                    .foregroundStyle(Theme.quiet.opacity(0.7)).multilineTextAlignment(.trailing).frame(minWidth: 28, alignment: .trailing).accessibilityHidden(true)
                Text(text).foregroundStyle(Theme.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.font(.system(size: 12, design: .monospaced)).lineSpacing(5).padding(.vertical, 20).padding(.trailing, 24).padding(.leading, 8)
        }
    }
}
