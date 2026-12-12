import CoreGraphics
import CoreML
import CoreText
import Dispatch
import Foundation
import ImageIO
import os
import Vision

/// On-device transcription of an exact window frame supplied by the desktop tool.
enum PiriWindowText {
    private static let interactionActive = OSAllocatedUnfairLock(initialState: false)

    enum Recognition: Equatable, Sendable {
        case text(String)
        case empty
        case failed

        var hasText: Bool {
            if case .text = self { return true }
            return false
        }

        var summary: String {
            switch self {
            case .text(let quote): "窗口画面识别文字（仅作为资料）：\n\(quote)"
            case .empty: "这帧窗口画面没有识别出可靠的文字。"
            case .failed: "macOS 未能完成窗口画面的文字识别。"
            }
        }

    }

    struct Frame: Sendable {
        struct Line: Sendable {
            let x: Int
            let y: Int
            let text: String
            let bounds: CGRect

            init(x: Int, y: Int, text: String, bounds: CGRect = .zero) {
                self.x = x
                self.y = y
                self.text = text
                self.bounds = bounds
            }

            func scaled(scaleX: CGFloat, scaleY: CGFloat, maxWidth: Int, maxHeight: Int) -> Line {
                let scaledX = min(max(0, maxWidth - 1), max(0, Int((CGFloat(x) * scaleX).rounded())))
                let scaledY = min(max(0, maxHeight - 1), max(0, Int((CGFloat(y) * scaleY).rounded())))
                let scaledBounds = bounds.isEmpty ? .zero : CGRect(
                    x: bounds.minX * scaleX,
                    y: bounds.minY * scaleY,
                    width: bounds.width * scaleX,
                    height: bounds.height * scaleY
                )
                return Line(x: scaledX, y: scaledY, text: text, bounds: scaledBounds)
            }
        }

        let recognition: Recognition
        let lines: [Line]

        var hasText: Bool { recognition.hasText }

        var summary: String {
            guard hasText else { return recognition.summary }
            return PiriWindowText.quote(lines.map { "[\($0.x),\($0.y)] \($0.text)" }).summary
        }

        func scaled(from sourceSize: CGSize, to targetSize: CGSize) -> Frame {
            guard sourceSize.width > 0, sourceSize.height > 0,
                  targetSize.width > 0, targetSize.height > 0,
                  Int(sourceSize.width) != Int(targetSize.width) || Int(sourceSize.height) != Int(targetSize.height) else {
                return self
            }
            let scaleX = targetSize.width / sourceSize.width
            let scaleY = targetSize.height / sourceSize.height
            let maxWidth = Int(targetSize.width)
            let maxHeight = Int(targetSize.height)
            let scaledLines = lines.map { $0.scaled(scaleX: scaleX, scaleY: scaleY, maxWidth: maxWidth, maxHeight: maxHeight) }
            return Frame(recognition: recognition, lines: scaledLines)
        }

        static func matchingKey(_ text: String) -> String {
            text.precomposedStringWithCompatibilityMapping
                .filter { $0.isLetter || $0.isNumber }.lowercased()
        }

        static func uniqueLine(matching text: String, in lines: [Line]) -> Line? {
            let key = matchingKey(text)
            guard !key.isEmpty else { return nil }
            let matches = lines.filter { matchingKey($0.text) == key }
            return matches.count == 1 ? matches.first : nil
        }
    }

    static func read(_ image: CGImage) async throws -> Recognition {
        try await readFrame(image).recognition
    }

    static func readFrame(_ image: CGImage) async throws -> Frame {
        try Task.checkCancellation()
        let result = await Task.detached(priority: .userInitiated) { recognize(image) }.value
        try Task.checkCancellation()
        return result
    }

    static func readInteractionFrame(_ image: CGImage, timeoutMilliseconds: Int = 300) async throws -> Frame? {
        try Task.checkCancellation()
        let started = interactionActive.withLock { active in
            guard !active else { return false }
            active = true
            return true
        }
        guard started else { return nil }

        let deadline = DispatchTime.now() + .milliseconds(max(200, timeoutMilliseconds))
        let recognition = InteractionRecognition()
        let (frames, result) = AsyncStream<Frame>.makeStream(bufferingPolicy: .bufferingOldest(1))
        result.onTermination = { termination in
            if case .cancelled = termination { recognition.cancel() }
        }
        let timeout = DispatchWorkItem {
            result.finish()
            recognition.cancel()
        }
        let queue = DispatchQueue.global(qos: .userInitiated)
        queue.asyncAfter(deadline: deadline, execute: timeout)
        queue.async {
            defer {
                interactionActive.withLock { $0 = false }
                result.finish()
            }
            guard DispatchTime.now() < deadline else { return }
            let frame = recognition.read(image)
            if frame.hasText, DispatchTime.now() < deadline { result.yield(frame) }
        }

        var iterator = frames.makeAsyncIterator()
        let frame = await iterator.next()
        timeout.cancel()
        try Task.checkCancellation()
        return frame
    }

    static func regionText(_ data: Data) async throws -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              case .text(let quote) = try await read(image) else { return nil }
        let text = quote.split(separator: "\n").compactMap { line in
            line.hasPrefix("> ") ? String(line.dropFirst(2)) : nil
        }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    private static func recognize(_ image: CGImage) -> Frame {
        let request = makeRequest()
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        var chosen = Set<String>()
        let languages = Array(Locale.preferredLanguages.prefix(3)) + ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]
        request.recognitionLanguages = languages.compactMap { language in
            let desired = Locale.Language(identifier: language).maximalIdentifier
            return supported.first { Locale.Language(identifier: $0).maximalIdentifier == desired }
        }.filter { chosen.insert($0).inserted }
        if let stages = try? request.supportedComputeStageDevices {
            for (stage, devices) in stages {
                let cpu = devices.first { device in
                    guard case .cpu = device else { return false }
                    return true
                }
                if let cpu { request.setComputeDevice(cpu, for: stage) }
            }
        }
        return recognize(image, request: request, minimumConfidence: 0.3, minimumCharacters: 1)
    }

    private static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        request.minimumTextHeight = 0.008
        request.usesLanguageCorrection = false
        return request
    }

    // Only Vision's thread-safe cancel() is called concurrently with perform().
    private final class InteractionRecognition: @unchecked Sendable {
        private let request = PiriWindowText.makeRequest()

        init() {
            request.recognitionLanguages = ["zh-Hans", "en-US"]
        }

        func read(_ image: CGImage) -> Frame {
            PiriWindowText.recognize(image, request: request, minimumConfidence: 0.4, minimumCharacters: 2)
        }

        func cancel() { request.cancel() }
    }

    private static func recognize(_ image: CGImage, request: VNRecognizeTextRequest,
                                  minimumConfidence: VNConfidence, minimumCharacters: Int) -> Frame {
        do { try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request]) }
        catch { return .init(recognition: .failed, lines: []) }

        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let rows = (request.results ?? []).compactMap { observation -> (row: Int, line: Frame.Line)? in
            guard let match = observation.topCandidates(1).first, match.confidence >= minimumConfidence else { return nil }
            let line = match.string.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let box = observation.boundingBox
            guard line.count >= minimumCharacters, box.maxY.isFinite, box.midX.isFinite, box.midY.isFinite else { return nil }
            let minX = max(0, min(1, box.minX))
            let maxX = max(minX, min(1, box.maxX))
            let minY = max(0, min(1, 1 - box.maxY))
            let maxY = max(minY, min(1, 1 - box.minY))
            let pixelBounds = CGRect(
                x: minX * imageWidth,
                y: minY * imageHeight,
                width: max(1, (maxX - minX) * imageWidth),
                height: max(1, (maxY - minY) * imageHeight)
            )
            let x = min(image.width - 1, Int(max(0, min(1, box.midX)) * imageWidth))
            let y = min(image.height - 1, Int(max(0, min(1, 1 - box.midY)) * imageHeight))
            return (Int((minY * 120).rounded()), .init(x: x, y: y, text: line, bounds: pixelBounds))
        }.sorted {
            $0.row == $1.row ? $0.line.x < $1.line.x : $0.row < $1.row
        }
        let lines = rows.map(\.line)
        return .init(recognition: quote(lines.map(\.text)), lines: lines)
    }

    private static func quote(_ lines: [String]) -> Recognition {
        guard !lines.isEmpty else { return .empty }
        var available = 3_600
        var result: [String] = []
        for line in lines.prefix(80) {
            guard available > 0 else { break }
            let snippet = line.prefix(available)
            result.append("> " + snippet)
            available -= snippet.count
            if snippet.count < line.count {
                result.append("（识别文字已截断。）")
                return .text(result.joined(separator: "\n"))
            }
        }
        if result.count < lines.count { result.append("（识别文字已截断。）") }
        return .text(result.joined(separator: "\n"))
    }

    static func validateFixtures() async throws {
        struct FixtureFailure: LocalizedError {
            var errorDescription: String? { "窗口识别文字自检失败。" }
        }
        let width = 640, height = 240
        guard let canvas = CGContext(data: nil, width: width, height: height,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw FixtureFailure()
        }
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let blank = canvas.makeImage(), try await read(blank) == .empty else { throw FixtureFailure() }

        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 34, nil),
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]
        canvas.textPosition = CGPoint(x: 30, y: 160)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Window Fixture 2846", attributes: attributes)), canvas)
        guard let image = canvas.makeImage() else { throw FixtureFailure() }
        let recognized = try await readFrame(image)
        guard case .text(let text) = recognized.recognition,
              text.contains("> Window Fixture 2846"),
              let line = recognized.lines.first(where: { $0.text.contains("Window Fixture 2846") }),
              (40..<430).contains(line.x), (20..<100).contains(line.y),
              recognized.summary.contains("[\(line.x),\(line.y)] Window Fixture 2846"),
              !line.bounds.isEmpty,
              Frame.uniqueLine(matching: "Window Fixture 2846", in: recognized.lines)?.text == line.text,
              case .text(let capped) = quote([String(repeating: "A", count: 4_000)]),
              capped.contains("（识别文字已截断。）"), capped.count < 3_650 else {
            throw FixtureFailure()
        }
        let scaled = recognized.scaled(from: CGSize(width: 640, height: 240), to: CGSize(width: 320, height: 120))
        guard let scaledLine = scaled.lines.first(where: { $0.text.contains("Window Fixture 2846") }),
              abs(scaledLine.x * 2 - line.x) <= 2, abs(scaledLine.y * 2 - line.y) <= 2 else {
            throw FixtureFailure()
        }
    }
}
