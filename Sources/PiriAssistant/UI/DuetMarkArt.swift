import PiKit
import SwiftUI

// Native port of the product page's L6 canvas. Its centered shape and ink
// paths have independent contours (especially the rays around the check).
public struct DuetMarkArt {
    public enum Clip: String, CaseIterable { case idle, work, write, done }
    public struct Frame { public let shape: Path, ink: Path }
    public static let interval = 0.083
    public static let root: URL = {
        if let directory = Bundle.main.resourceURL?.appendingPathComponent("Duet"),
           FileManager.default.fileExists(atPath: directory.path) { return directory }
        return PlaudeEdition.resourceRoot.appendingPathComponent("Resources/Reference/Duet")
    }()
    public static let shared = Task.detached(priority: .userInitiated) { try DuetMarkArt(root: root) }
    public let frames: [Clip: [Frame]]
    public let captions: [String: [String: String]]

    init(root: URL) throws {
        let decoder = JSONDecoder()
        let data = try Data(contentsOf: root.appendingPathComponent("duet-mark.json"))
        let raw = try decoder.decode([String: [[String]]].self, from: data)
        frames = try Dictionary(uniqueKeysWithValues: Clip.allCases.map { clip in
            guard let pairs = raw[clip.rawValue], !pairs.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            return (clip, try pairs.map { pair -> Frame in
                guard pair.count == 2 else { throw CocoaError(.fileReadCorruptFile) }
                return try Frame(shape: Self.path(pair[0]), ink: Self.path(pair[1]))
            })
        })
        captions = try decoder.decode([String: [String: String]].self,
            from: Data(contentsOf: root.appendingPathComponent("login-captions.json")))
    }

    private static func path(_ value: String) throws -> Path {
        var result = Path()
        for contour in value.split(separator: "Z") {
            guard contour.first == "M" else { throw CocoaError(.fileReadCorruptFile) }
            for (index, pair) in contour.dropFirst().split(separator: "L").enumerated() {
                let fields = pair.split(separator: " ")
                guard fields.count == 2, let x = Double(fields[0]), let y = Double(fields[1]) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let p = CGPoint(x: x, y: y)
                if index == 0 { result.move(to: p) } else { result.addLine(to: p) }
            }
            result.closeSubpath()
        }
        return result
    }

    public func frame(_ clip: Clip, step: Int) -> Frame {
        let sequence = frames[clip]!
        return sequence[step % sequence.count]
    }
}
