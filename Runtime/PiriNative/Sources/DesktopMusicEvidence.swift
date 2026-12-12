import CoreGraphics
import CoreText
import Foundation
import Vision

struct DesktopMusicEvidence: Sendable {
    struct Track: Sendable {
        let title: String
        let artist: String
        let bounds: CGRect

        var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

        func matches(title: String, artist: String) -> Bool {
            matches(title: title) && Self.key(self.artist) == Self.key(artist)
        }

        func matches(title: String) -> Bool {
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return Self.key(self.title) == Self.key(title)
                || Self.key(Self.primaryTitle(self.title)) == Self.key(Self.primaryTitle(title))
        }

        func sameRecording(as other: Self) -> Bool {
            matches(title: other.title, artist: other.artist)
        }

        private static func primaryTitle(_ title: String) -> String {
            // The recommendation row can append a Chinese translation to a Japanese
            // title. The player bar may use another translation or omit it entirely.
            let normalized = title.precomposedStringWithCompatibilityMapping
            guard normalized.hasSuffix(")"), let start = normalized.lastIndex(of: "(") else { return title }
            let original = String(normalized[..<start])
            let suffix = normalized[normalized.index(after: start)..<normalized.index(before: normalized.endIndex)]
            guard DesktopDailyRecommendation.hasJapaneseScript(original),
                  suffix.range(of: #"^\s*\p{Han}[\p{Han}\p{Zs}]{1,23}\s*$"#, options: .regularExpression) != nil,
                  suffix.range(of: #"版|翻唱|现场|演奏|原声|原唱|纯音乐|伴奏|混音|重制|重录|重混|清唱|合唱|独唱|独奏|剪辑|试听|加速|减速"#,
                               options: .regularExpression) == nil else { return title }
            return original
        }

        private static func key(_ value: String) -> String {
            let simplified = value.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? value
            return simplified.precomposedStringWithCompatibilityMapping
                .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
                .split(whereSeparator: \.isWhitespace).joined()
        }
    }

    struct Playback: Sendable {
        let track: Track?
        let transport: Transport

        var playingTrack: Track? { transport == .playing ? track : nil }
    }

    let dailyEntry: CGRect?
    let isDailyList: Bool
    let tracks: [Track]
    let playback: Playback?

    enum Transport: Sendable {
        case playing, paused, unknown
    }

    var summary: String {
        var lines: [String] = []
        if let entry = dailyEntry {
            lines.append("窗口文字定位到「每日推荐」入口，坐标 \(Int(entry.midX)),\(Int(entry.midY))。")
        }
        if isDailyList { lines.append("已读到每日推荐页标题及列表标记。") }
        if !tracks.isEmpty {
            lines.append(isDailyList
                ? "每日推荐中可以成对读到的标题和歌手，请与同一行画面核对："
                : "当前歌单列表中可以成对读到的标题和歌手，请与同一行画面核对：")
            lines.append(contentsOf: tracks.map {
                "《\($0.title)》 / \($0.artist)  (\(Int($0.center.x)),\(Int($0.center.y)))"
            })
        }
        if let track = playback?.playingTrack {
            lines.append("已核实播放中：《\(track.title)》 / \(track.artist)。")
            return lines.joined(separator: "\n")
        }
        if let track = playback?.track { lines.append("播放器底栏显示《\(track.title)》 / \(track.artist)。") }
        if playback?.transport == .playing { lines.append("底栏按钮显示暂停标记，界面显示播放中。") }
        if playback?.transport == .paused { lines.append("底栏按钮显示播放标记，界面显示已暂停。") }
        return lines.joined(separator: "\n")
    }

    func scaled(scaleX: CGFloat, scaleY: CGFloat) -> Self {
        guard scaleX.isFinite, scaleY.isFinite, scaleX > 0, scaleY > 0,
              abs(scaleX - 1) > 0.001 || abs(scaleY - 1) > 0.001 else { return self }
        func map(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX * scaleX, y: rect.minY * scaleY,
                   width: rect.width * scaleX, height: rect.height * scaleY)
        }
        return Self(
            dailyEntry: dailyEntry.map(map),
            isDailyList: isDailyList,
            tracks: tracks.map { Track(title: $0.title, artist: $0.artist, bounds: map($0.bounds)) },
            playback: playback
        )
    }

    private struct TextBox {
        let text: String
        let bounds: CGRect
    }

    private static let listOCR = RecognitionQueue(label: "local.piri.music-list-ocr")
    private static let playbackOCR = RecognitionQueue(label: "local.piri.music-playback-ocr")
    private static let songNumber = try! NSRegularExpression(pattern: #"^\d{2,3}$"#)
    private static let dailyLabel = try! NSRegularExpression(
        pattern: #"每日(?:歌曲)?推[荐薦]|Daily (?:Song )?Recommendations?"#,
        options: [.caseInsensitive]
    )
    private static let dateLabel = try! NSRegularExpression(pattern: #"\d{1,2}\s*[/／]\s*\d{1,2}"#)
    private static let croppedOrUnclear = try! NSRegularExpression(pattern: #"\.{2,}|…|\d{2,4}\s*[,，]\s*\d{2,4}"#)
    private static let badgeFragment = try! NSRegularExpression(pattern: #"^(?:VP|VI|V[Pp])\s+"#)
    private static let mixedBadge = try! NSRegularExpression(pattern: #"^[\p{Han}\d]{2,6}\s+[A-Za-z]|^[A-Z]{2,4}\s+\p{Han}"#)
    private static let tags = try! NSRegularExpression(
        pattern: #"^(?:(?:超清母带|高清母带|臻品母带|Hi-Res|VIP|MV[sSyY]?)\s*)+"#,
        options: [.caseInsensitive]
    )

    static func read(_ image: CGImage, scale: CGFloat) async -> Self? {
        // Preserve footer evidence even when the much larger list takes too long.
        async let list = listOCR.read(timeout: .milliseconds(680)) { recognizeList(image) }
        async let playback = readPlayback(image, scale: scale)
        let (rows, state) = await (list, playback)
        guard rows != nil || state != nil else { return nil }
        return Self(dailyEntry: rows?.entry, isDailyList: rows?.isDailyList ?? false,
                    tracks: rows?.tracks ?? [], playback: state)
    }

    static func readPlayback(_ image: CGImage, scale: CGFloat) async -> Playback? {
        guard scale.isFinite, scale > 0 else { return nil }
        // The transport glyph can be verified even while the first OCR model is warming up.
        async let state = Task.detached(priority: .userInitiated) { transport(in: image, scale: scale) }.value
        let track: Track? = await playbackOCR.read(timeout: .milliseconds(650)) {
            let footer = CGRect(x: 74 * scale, y: CGFloat(image.height) - 73 * scale,
                                width: 295 * scale, height: 66 * scale).integral
                .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard !footer.isEmpty, let crop = image.cropping(to: footer) else { return nil }
            let boxes = readBoxes(withoutFooterBadges(crop), origin: footer.origin)
            return readFooter(boxes, in: footer, scale: scale)
        }
        let transport = await state
        guard !Task.isCancelled, track != nil || transport != .unknown else { return nil }
        return Playback(track: track, transport: transport)
    }

    static func prewarm() { _ = warmup }

    private static let warmup: Void = {
        playbackOCR.prepare {
            guard let canvas = CGContext(data: nil, width: 540, height: 130, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            canvas.setFillColor(gray: 1, alpha: 1)
            canvas.fill(CGRect(x: 0, y: 0, width: 540, height: 130))
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 32, nil),
                .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
            ]
            let text = NSAttributedString(string: "每日推荐    あいうえお    Music", attributes: attributes)
            canvas.textPosition = CGPoint(x: 24, y: 62)
            CTLineDraw(CTLineCreateWithAttributedString(text), canvas)
            if let image = canvas.makeImage() { _ = readBoxes(image) }
        }
    }()

    private struct RecognitionQueue: Sendable {
        let work: DispatchQueue
        let available = DispatchSemaphore(value: 1)

        init(label: String) { work = DispatchQueue(label: label, qos: .userInitiated) }

        func prepare(_ recognize: @escaping @Sendable () -> Void) {
            guard claim() else { return }
            work.async {
                recognize()
                available.signal()
            }
        }

        func read<Value: Sendable>(timeout: DispatchTimeInterval, _ recognize: @escaping @Sendable () -> Value?) async -> Value? {
            guard !Task.isCancelled, claim() else { return nil }
            return await withCheckedContinuation { continuation in
                let job = Recognition(continuation)
                work.async {
                    let result = recognize()
                    available.signal()
                    job.complete(result)
                }
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                    job.complete(nil)
                }
            }
        }

        private func claim() -> Bool { available.wait(timeout: .now()) == .success }
    }

    private final class Recognition<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value?, Never>?

        init(_ continuation: CheckedContinuation<Value?, Never>) {
            self.continuation = continuation
        }

        func complete(_ evidence: Value?) {
            let pending = lock.withLock {
                let pending = continuation
                continuation = nil
                return pending
            }
            pending?.resume(returning: evidence)
        }
    }

    private struct List: Sendable {
        let entry: CGRect?
        let isDailyList: Bool
        let tracks: [Track]
    }

    private static func recognizeList(_ image: CGImage) -> List? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width >= 550, height >= 340,
              let crop = image.cropping(to: CGRect(x: 0, y: 0, width: floor(width * 0.68), height: height)) else { return nil }
        let boxes = readBoxes(crop)
        let labels = boxes.filter { $0.bounds.midY < height * 0.23 && namesDailyRecommendations($0.text) }
        let headers = boxes.filter {
            $0.bounds.midY < height * 0.26 && $0.bounds.minX > width * 0.10 && $0.bounds.minX < width * 0.47
        }
        let hasDailyHeading = labels.contains {
            $0.bounds.minX > width * 0.10 && matches(dateLabel, in: $0.text)
        }
        let hasDailyDescription = headers.contains {
            $0.text.contains("每天") && ($0.text.contains("更新") || $0.text.contains("音乐口味"))
        }
        let hasListMarker = headers.contains {
            $0.text.contains("播放全部") || $0.text == "标题" || $0.text == "標題"
                || $0.text.localizedCaseInsensitiveContains("Play All")
        }
        let isDailyList = !labels.isEmpty && (hasDailyDescription || hasDailyHeading && hasListMarker)
        let dailyEntry = isDailyList || hasListMarker ? nil : labels.first {
            $0.bounds.midY < height * 0.19 && $0.bounds.minX < width * 0.46
                && $0.bounds.height < height * 0.023
                && !$0.text.contains("听起") && !matches(dateLabel, in: $0.text)
        }?.bounds

        // Extract numbered track rows even after scrolling past the top "每日歌曲推荐" header
        // or when browsing another NetEase playlist/search result list.
        return List(entry: dailyEntry, isDailyList: isDailyList,
                    tracks: readRows(boxes, width: width, height: height))
    }

    private static func readBoxes(_ image: CGImage, origin: CGPoint = .zero) -> [TextBox] {
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ja-JP", "zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.007
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        return (request.results ?? []).compactMap { row -> TextBox? in
            guard let candidate = row.topCandidates(1).first, candidate.confidence >= 0.3 else { return nil }
            let bounds = row.boundingBox
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 150 else { return nil }
            return TextBox(
                text: text,
                bounds: CGRect(x: origin.x + bounds.minX * width, y: origin.y + (1 - bounds.maxY) * height,
                               width: bounds.width * width, height: bounds.height * height)
            )
        }
    }

    /// The standard footer renders the title and artist in neutral text. Remove the colored VIP
    /// badge before OCR so the recognizer cannot append misread badge letters to the actual title.
    private static func withoutFooterBadges(_ image: CGImage) -> CGImage {
        let stride = image.width * 4
        guard let canvas = CGContext(data: nil, width: image.width, height: image.height,
                                     bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let storage = canvas.data else { return image }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = storage.assumingMemoryBound(to: UInt8.self)
        for y in 0..<image.height {
            let background = bytes[y * stride + (image.width - 1) * 4]
            for x in 0..<image.width {
                let offset = y * stride + x * 4
                let red = Int(bytes[offset])
                if red - Int(bytes[offset + 1]) >= 18, red - Int(bytes[offset + 2]) >= 14 {
                    bytes[offset] = background
                    bytes[offset + 1] = background
                    bytes[offset + 2] = background
                }
            }
        }
        return canvas.makeImage() ?? image
    }

    // Recognize the playback glyph within the standard red NetEase control.
    // Other skins and unusual geometry deliberately produce no state.
    private static func transport(in image: CGImage, scale: CGFloat) -> Transport {
        let width = image.width
        let height = image.height
        let half = max(10, Int((46 * scale).rounded(.up)))
        let cropHeight = max(25, Int((94 * scale).rounded(.up)))
        guard width > half * 2, height > cropHeight,
              let strip = image.cropping(to: CGRect(x: width / 2 - half, y: height - cropHeight,
                                                    width: half * 2, height: cropHeight)) else { return .unknown }
        let stride = strip.width * 4
        var storage = [UInt8](repeating: 0, count: stride * strip.height)
        let rendered: Bool = storage.withUnsafeMutableBytes { bytes in
            guard let canvas = CGContext(data: bytes.baseAddress, width: strip.width, height: strip.height,
                                         bitsPerComponent: 8, bytesPerRow: stride,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                             | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            canvas.draw(strip, in: CGRect(x: 0, y: 0, width: strip.width, height: strip.height))
            return true
        }
        guard rendered else { return .unknown }

        var redPixels = Set<Int>()
        for y in 0..<strip.height {
            for x in 0..<strip.width {
                let index = y * stride + x * 4
                let red = Int(storage[index])
                let green = Int(storage[index + 1])
                let blue = Int(storage[index + 2])
                if red > 175, red - green > 60, red - blue > 45, green < 155 {
                    redPixels.insert(y * strip.width + x)
                }
            }
        }
        var candidates: [(x: Int, y: Int, radius: Int)] = []
        while let first = redPixels.popFirst() {
            var pixels = [first]
            var cursor = 0
            var left = first % strip.width
            var right = left
            var top = first / strip.width
            var bottom = top
            while cursor < pixels.count {
                let index = pixels[cursor]
                cursor += 1
                let x = index % strip.width
                let y = index / strip.width
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
                let adjacent = [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                for (nextX, nextY) in adjacent where (0..<strip.width).contains(nextX) && (0..<strip.height).contains(nextY) {
                    let next = nextY * strip.width + nextX
                    if redPixels.remove(next) != nil { pixels.append(next) }
                }
            }
            let diameter = right - left + 1
            let componentHeight = bottom - top + 1
            let x = (left + right) / 2
            let y = (top + bottom) / 2
            guard (24...55).contains(CGFloat(diameter) / scale), abs(diameter - componentHeight) <= max(2, diameter / 7),
                  abs(x - half) <= max(3, Int(9 * scale)), abs(y - strip.height / 2) <= strip.height / 3,
                  pixels.count > diameter * componentHeight / 2 else { continue }
            candidates.append((x, y, min(diameter, componentHeight) / 2))
        }
        guard candidates.count == 1, let button = candidates.first else { return .unknown }
        let extent = max(3, Int(Double(button.radius) * 0.46))
        let glyphRows = 2 * extent + 1
        let columns: [Int] = (-extent...extent).map { dx in
            (-extent...extent).reduce(into: 0) { count, dy in
                let index = (button.y + dy) * stride + (button.x + dx) * 4
                if storage[index] >= 220, storage[index + 1] >= 205, storage[index + 2] >= 205 { count += 1 }
            }
        }
        let left = columns[..<extent].max() ?? 0
        let right = columns[(extent + 1)...].max() ?? 0
        let center = columns[extent]
        if center <= 1, min(left, right) * 2 >= glyphRows, abs(left - right) <= 3 { return .playing }
        if center * 4 >= glyphRows, left * 3 >= glyphRows, left > right + 1 { return .paused }
        return .unknown
    }

    private static func readRows(_ boxes: [TextBox], width: CGFloat, height: CGFloat) -> [Track] {
        let numberedRows = boxes.filter {
            $0.bounds.minX > width * 0.11 && $0.bounds.minX < width * 0.38
                && $0.bounds.midY > height * 0.08 && $0.bounds.midY < height * 0.90
                && matches(songNumber, in: $0.text)
        }.sorted { $0.bounds.midY < $1.bounds.midY }
        return numberedRows.prefix(16).compactMap { number in
            let adjacent = boxes.filter {
                $0.bounds.minX > number.bounds.maxX + width * 0.023
                    && $0.bounds.minX < number.bounds.maxX + width * 0.13
                    && abs($0.bounds.midY - number.bounds.midY) < height * 0.023
                    && !matches(songNumber, in: $0.text)
            }
            guard let title = adjacent.filter({ $0.bounds.midY <= number.bounds.midY + height * 0.002 })
                .min(by: { $0.bounds.minX < $1.bounds.minX }),
                  !matches(croppedOrUnclear, in: title.text),
                  let artist = adjacent.filter({
                      $0.bounds.midY > title.bounds.midY + height * 0.009
                          && $0.bounds.midY > number.bounds.midY
                  }).min(by: { $0.bounds.minX < $1.bounds.minX }),
                  let artistName = artistText(artist.text) else { return nil }
            return Track(title: title.text, artist: artistName, bounds: title.bounds)
        }
    }

    private static func readFooter(_ boxes: [TextBox], in footer: CGRect, scale: CGFloat) -> Track? {
        let lines = boxes.filter {
            (78...142).contains($0.bounds.minX / scale)
                && $0.bounds.maxX <= footer.maxX - 3 * scale
        }.sorted { $0.bounds.midY < $1.bounds.midY }
        guard let title = lines.first,
              !matches(croppedOrUnclear, in: title.text),
              let artist = lines.first(where: {
                  (13...39).contains(($0.bounds.midY - title.bounds.midY) / scale)
                      && abs($0.bounds.minX - title.bounds.minX) <= 12 * scale
              }), let artistName = artistText(artist.text) else { return nil }
        return Track(title: title.text, artist: artistName, bounds: title.bounds)
    }

    private static func artistText(_ text: String) -> String? {
        var name = tags.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: "")
        // On the music client the tier and video badges appear before the
        // artist. Vision occasionally merges them into the line.
        if let badge = name.range(of: #"\s(?:VIP|MV[sSyY]?)\s+"#, options: [.regularExpression, .backwards]) {
            name = String(name[badge.upperBound...])
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.rangeOfCharacter(from: .letters) != nil,
              !matches(croppedOrUnclear, in: name), !matches(badgeFragment, in: name),
              !matches(mixedBadge, in: name) else { return nil }
        return name
    }

    private static func namesDailyRecommendations(_ text: String) -> Bool {
        matches(dailyLabel, in: text)
    }

    private static func matches(_ regex: NSRegularExpression, in value: String) -> Bool {
        regex.firstMatch(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value)) != nil
    }
}
