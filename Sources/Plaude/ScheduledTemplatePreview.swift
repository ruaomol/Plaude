import SwiftUI

// Native translation of ccd3f68fe zc/Bc/Vc and its six preview renderers.
// These are decorative template examples, never live calendar or task results.
enum ScheduledPreviewPalette {
    static let primary = Theme.adaptive(0x0b0b0b, 0xf0efec)
    static let secondary = Theme.adaptive(0x52514e, 0xc3c2b7)
    static let muted = Color(hex: 0x898781)
    static let paper = Theme.adaptive(0xffffff, 0x1a1a19)
    private static let alphaBase = Theme.adaptive(0x0b0b0b, 0xffffff)
    static let alpha1 = alphaBase.opacity(0.05)
    static let alpha2 = alphaBase.opacity(0.1)
    static let alpha3 = alphaBase.opacity(0.2)
    static let control = alpha2
    static let accent = Color(hex: 0x2a78d6)
    static let borderAccent = Theme.adaptive(0x86b6ef, 0x0d366b)
    static let danger = Color(hex: 0xd03b3b)
}

struct ScheduledTemplatePreview: View {
    let kind: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { contents }
            .font(Theme.sans(10)).foregroundStyle(ScheduledPreviewPalette.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(8)
            .background(ScheduledPreviewPalette.paper, in: RoundedRectangle(cornerRadius: 6))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(ScheduledPreviewPalette.alpha2, lineWidth: 1))
            .shadow(color: Color(hex: 0x0b0b0b).opacity(0.07), radius: 2, y: 2)
            .shadow(color: .black.opacity(0.24), radius: 8, y: 6)
    }
    @ViewBuilder private var contents: some View {
        switch kind {
        case "brief": // Hc
            heading("今日简报", size: 11)
            HStack(spacing: 6) {
                ZStack { RoundedRectangle(cornerRadius: 2).fill(ScheduledPreviewPalette.accent); CDSIcon(symbol: "Check", size: 8).foregroundStyle(.white) }.frame(width: 10, height: 10)
                line(80)
            }
            HStack(spacing: 6) { RoundedRectangle(cornerRadius: 2).stroke(ScheduledPreviewPalette.alpha3, lineWidth: 1).frame(width: 10, height: 10); line(56) }
        case "inbox": // Gc
            HStack(spacing: 6) { Circle().fill(ScheduledPreviewPalette.danger).frame(width: 6, height: 6); heading("高优先级") }
            VStack(alignment: .leading, spacing: 6) { line(102.67); line(84) }.padding(.top, 4)
        case "meeting": // Kc
            VStack(alignment: .leading, spacing: 0) {
                heading("产品评审")
                Text("45 分钟后").font(Theme.sans(9)).foregroundStyle(ScheduledPreviewPalette.muted)
            }
            HStack(spacing: -2) {
                ForEach(0..<4) { _ in ZStack { Circle().fill(ScheduledPreviewPalette.control); CDSIcon(symbol: "User", size: 8) }.frame(width: 12, height: 12) }
            }
        case "review": // Uc: radius 14 in a 36-point viewBox, 5/7 complete.
            HStack(spacing: 8) {
                ZStack {
                    Circle().stroke(ScheduledPreviewPalette.alpha2, lineWidth: 3)
                    Circle().trim(from: 0, to: 5.0 / 7).stroke(ScheduledPreviewPalette.borderAccent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                }.frame(width: 28, height: 28).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) { heading("5 项已完成"); Text("2 项待处理").font(Theme.sans(9)).foregroundStyle(ScheduledPreviewPalette.muted) }
            }
        case "ideas": // qc
            heading("3 个内容选题", size: 11)
            ForEach(Array([CGFloat(80), 64, 56].enumerated()), id: \.offset) { index, width in
                HStack(spacing: 6) { Text("\(index + 1).").font(Theme.sans(9)).monospacedDigit().foregroundStyle(ScheduledPreviewPalette.muted).frame(width: 8, alignment: .leading); line(width) }
            }
        case "monitor": // Wc
            heading("播客中提及")
            line(64)
            line(48)
        default: EmptyView()
        }
    }
    private func heading(_ text: String, size: CGFloat = 10) -> some View {
        Text(text).font(Theme.sans(size, weight: .medium)).foregroundStyle(ScheduledPreviewPalette.primary).lineLimit(1)
    }
    private func line(_ width: CGFloat) -> some View { Capsule().fill(ScheduledPreviewPalette.alpha2).frame(width: width, height: 6) }
}
