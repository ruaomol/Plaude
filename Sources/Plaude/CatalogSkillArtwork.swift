import PiKit
import AppKit
import SwiftUI

/// Shares the exact vector paths and stable name rules with the directory.
/// Images are cached vectors; opening a detail creates no additional WebView.
@MainActor enum CatalogSkillImages {
    private struct Rule: Decodable { let subject: String; let pattern: String }
    private struct Artwork: Decodable {
        let subjects: [String]
        let tones: [String]
        let drawings: [String: [String]]
        let skillRules: [Rule]
    }
    private static let artwork: Artwork = {
        let source = PlaudeEdition.resourceRoot.appendingPathComponent("Resources/Icons/catalog-handdrawn.json")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Icons/catalog-handdrawn.json")
        let url = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? source
        guard let data = try? Data(contentsOf: url), let art = try? JSONDecoder().decode(Artwork.self, from: data), !art.subjects.isEmpty, !art.tones.isEmpty else {
            preconditionFailure("Missing shared catalogue artwork")
        }
        return art
    }()
    private static let rules = artwork.skillRules.map { ($0.subject, try! NSRegularExpression(pattern: $0.pattern)) }
    private static let images = NSCache<NSString, NSImage>()
    static func identity(_ name: String) -> (subject: String, tone: Int) {
        let leaf = String(name.lowercased().split(separator: ":", omittingEmptySubsequences: false).last ?? "").split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        let normalized = leaf.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "[_\\s]+", with: "-", options: .regularExpression)
        var hash: UInt32 = 2166136261
        for unit in normalized.utf16 { hash = (hash ^ UInt32(unit)) &* 16777619 }
        let range = NSRange(normalized.startIndex..., in: normalized)
        let subject = rules.first { $0.1.firstMatch(in: normalized, range: range) != nil }?.0 ?? artwork.subjects[Int(hash) % artwork.subjects.count]
        return (subject, Int(hash) % artwork.tones.count)
    }
    static func image(name: String, dark: Bool) -> NSImage? {
        let identity = identity(name), key = "\(identity.subject):\(identity.tone):\(dark)" as NSString
        if let cached = images.object(forKey: key) { return cached }
        guard let paths = artwork.drawings[identity.subject], let wash = paths.first else { return nil }
        let ink = dark ? "#f0efec" : "#1b1b19", opacity = dark ? "0.25" : "0.65"
        let strokes = paths.map { "<path d=\"\($0)\"/>" }.joined()
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\" viewBox=\"0 0 64 64\" fill=\"none\" stroke=\"\(ink)\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"\(wash)\" fill=\"\(artwork.tones[identity.tone])\" opacity=\"\(opacity)\" stroke=\"none\"/>\(strokes)</svg>"
        guard let image = NSImage(data: Data(svg.utf8)) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }
}

struct CatalogSkillArtwork: View {
    @Environment(\.colorScheme) private var colorScheme
    let name: String
    var size: CGFloat = 48
    var body: some View {
        if let image = CatalogSkillImages.image(name: name, dark: colorScheme == .dark) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}
