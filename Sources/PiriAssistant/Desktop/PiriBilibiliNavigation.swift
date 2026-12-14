import Foundation

/// The desktop client's sidebar and top tabs lead to different feeds. Locate the
/// current labels in this window rather than using fixed screen coordinates.
enum PiriBilibiliNavigation {
    static let bundleID = "com.bilibili.bilibiliPC"
    static let confirmed = "已核对首页顶部的「热门」页，页面包含热门分类。"

    static func requestedTitle(in request: String) -> String? {
        let pattern = #"打[开開][^。《》\n]{0,32}《([^《》\n]{2,100})》"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: request, range: NSRange(request.startIndex..., in: request)),
              let range = Range(match.range(at: 1), in: request) else { return nil }
        return String(request[range])
    }

    static func titleAnchor(_ title: String, in lines: [PiriWindowText.Frame.Line],
                            imageSize: CGSize) -> PiriWindowText.Frame.Line? {
        PiriWindowText.Frame.uniqueLine(matching: title, in: lines.filter { Double($0.y) > imageSize.height * 0.17 })
    }

    enum Step {
        case arrived
        case click(PiriWindowText.Frame.Line)
        case waitForLabels
    }

    static func requested(in request: String) -> Bool {
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        return request.range(of: #"哔哩哔哩|嗶哩嗶哩|\bbilibili\b|\bb\s*站"#, options: options) != nil
            && request.range(of: #"热门|熱門|\bpopular\b|\btrending\b"#, options: options) != nil
            && request.range(of: #"(?:不要|不用|别|\b(?:not|never|without)\b)[^，。；,.!?]{0,20}(?:热门|熱門|popular|trending)"#, options: options) == nil
    }

    static func step(in lines: [PiriWindowText.Frame.Line], imageSize: CGSize) -> Step {
        func normalize(_ text: String) -> String {
            text.replacingOccurrences(of: "門", with: "门")
                .replacingOccurrences(of: "綜", with: "综")
                .replacingOccurrences(of: "週", with: "周")
                .replacingOccurrences(of: "榜單", with: "榜单")
                .filter { !$0.isWhitespace }
        }
        let labels = lines.map { (normalize($0.text), $0) }
        let top = labels.filter { Double($0.1.y) < imageSize.height * 0.085 }
        let feedTabs = labels.filter { Double($0.1.y) >= imageSize.height * 0.085
            && Double($0.1.y) < imageSize.height * 0.23 }
        let categories = ["综合热门", "每周必看", "入站必刷", "排行榜"]
        let categoryCount = categories.filter { category in
            feedTabs.contains { $0.0.contains(category) }
        }.count
        if categoryCount >= 2 { return .arrived }

        let hasNeighboringTabs = top.contains { ["推荐", "推薦", "追番", "直播", "影视", "影視"].contains($0.0) }
        let popular = top.filter { $0.0 == "热门" }
        if hasNeighboringTabs, popular.count == 1, let match = popular.first { return .click(match.1) }

        let home = labels.filter { $0.0 == "首页" && Double($0.1.x) < imageSize.width * 0.13 }
        if !hasNeighboringTabs, home.count == 1, let match = home.first { return .click(match.1) }
        return .waitForLabels
    }
}
