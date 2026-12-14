import SwiftUI

struct CuetRewritePreview: View {
    let runs: [CuetRewrite.Run]
    let palette: CuetPalette

    private var marked: AttributedString {
        var result = AttributedString()
        for run in runs {
            var text = AttributedString(run.text)
            switch run.change {
            case .same: text.foregroundColor = palette.ink
            case .added:
                text.backgroundColor = palette.positiveSoft
                text.foregroundColor = palette.positive
            case .removed:
                text.strikethroughStyle = .single
                text.foregroundColor = palette.danger
            }
            result.append(text)
        }
        return result
    }

    var body: some View {
        Text(marked).font(CuetFont.sans(14)).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true).padding(12)
            .background(palette.replyBubble, in: RoundedRectangle(cornerRadius: 16))
    }
}
