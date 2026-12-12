import AppKit
import WebKit
import PiKit

/// A dedicated alpha mask. Marking the colored pet bitmap as a template would
/// fill its opaque eyes as well and keep the desktop artwork's large top inset.
@MainActor enum ClawdMenuBarArtwork {
    static let image: NSImage? = {
        let source = PlaudeEdition.resourceRoot.appendingPathComponent("Resources/Icons/clawd-menubar.svg")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Icons/clawd-menubar.svg")
        let url = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? source
        guard let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 19, height: 19)
        image.isTemplate = true
        image.accessibilityDescription = "Clawd"
        return image
    }()
}

enum ClawdAssets {
    static var directory: URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Clawd"), FileManager.default.fileExists(atPath: bundled.appendingPathComponent("theme.json").path) { return bundled }
        // SwiftPM development runs use exactly the assets packaged by build-app.
        return PlaudeEdition.resourceRoot.appendingPathComponent("Resources/Clawd")
    }
    static let theme: DesktopClawdTheme = {
        do { return try DesktopClawdTheme(data: Data(contentsOf: directory.appendingPathComponent("theme.json"))) }
        catch { preconditionFailure("Missing or invalid bundled Clawd theme: \(error)") }
    }()
}

/// Code-provider pixel mascot variants derived on top of Clawd's exact 15x16 grid:
/// - plaude: original terracotta Clawd
/// - codexDragon: GPT龙娘-inspired white-silver & champagne-gold pixel dragon Clawd
/// - antigravityCat: Obsidian Prism-inspired violet pixel cat Clawd
enum ClawdProviderSkin: String, Equatable {
    case plaude
    case codexDragon
    case antigravityCat
}

/// The upstream desktop artwork includes a ground plane at y=15. On a
/// composer edge it reads as an underline. Keep this adaptation shared by
/// native, WebKit and first-frame rendering; never modify the pinned assets.
enum ClawdArtworkSource {
    /// Replace only the local SVG's face. The torso, phone, feet and activity
    /// animation stay in the original coordinate system and remain untouched.
    static func withFace(_ svg:String,face:URL?)->String {
        guard let face,let source=try? String(contentsOf:face,encoding:.utf8),
              let document=try? XMLDocument(xmlString:svg,options:.nodePreserveAll),
              let drawing=try? XMLDocument(xmlString:source,options:.nodePreserveAll),
              let eyes=(try? document.nodes(forXPath:"//*[@id='eyes-js']"))?.first as? XMLElement else { return svg }
        // AppKit's static SVG decoder can paint CSS-hidden groups. Include
        // only the visible face so its resting eyes cannot overlap the bars.
        for rest in (try? drawing.nodes(forXPath:"//*[@class='face-rest']")) ?? [] { rest.detach() }
        guard let children=drawing.rootElement()?.children else { return svg }
        for mouth in (try? document.nodes(forXPath:"//*[@class='call-mouth']")) ?? [] { mouth.detach() }
        eyes.setChildren(children.map { $0.copy() as! XMLNode })
        return document.xmlString
    }
    static func withoutGroundPlane(_ svg: String) -> String {
        var result = svg.replacingOccurrences(of: "<g\\b[^>]*id=\"shadow-js\"[^>]*>[\\s\\S]*?</g>", with: "", options: .regularExpression)
        // Only the character's two ground footprints (self-closing or animated <rect>...</rect>).
        // A building prop also has a black y=15 rectangle at x=16; it belongs to the drawing.
        for (x, width) in [("3", "9"), ("-1", "17")] {
            let base = "<rect\\b(?=[^>]*\\bx=\"\(x)\")(?=[^>]*\\by=\"15\")(?=[^>]*\\bwidth=\"\(width)\")(?=[^>]*\\bheight=\"1\")(?=[^>]*\\bfill=\"#(?:000000|000)\")"
            result = result.replacingOccurrences(of: base + "[^>]*/>", with: "", options: .regularExpression)
            result = result.replacingOccurrences(of: base + "[^/>]*>[\\s\\S]*?</rect>", with: "", options: .regularExpression)
        }
        return result
    }

    /// Returns ranges of `<defs>`, `<clipPath>`, and `<mask>` blocks that must be
    /// skipped when locating the visible torso `<rect>` (e.g. `clawd-aegyo-shy.svg`,
    /// `clawd-idle-reading.svg`, and `clawd-about-hero.svg` define `<clipPath id="inside-torso">`
    /// with an identical `<rect x="2" y="6" width="11" height="7"/>` inside `<defs>`).
    private static func hiddenDefinitionRanges(in svg: String) -> [Range<String.Index>] {
        let patterns = [
            "<defs\\b[^>]*>[\\s\\S]*?</defs>",
            "<clipPath\\b[^>]*>[\\s\\S]*?</clipPath>",
            "<mask\\b[^>]*>[\\s\\S]*?</mask>"
        ]
        var ranges: [Range<String.Index>] = []
        for pattern in patterns {
            var searchStart = svg.startIndex
            while searchStart < svg.endIndex,
                  let range = svg.range(of: pattern, options: .regularExpression, range: searchStart..<svg.endIndex) {
                ranges.append(range)
                searchStart = range.upperBound
            }
        }
        return ranges
    }

    private static func firstVisibleMatch(in svg: String, pattern: String, excluding excluded: [Range<String.Index>]) -> Range<String.Index>? {
        var searchStart = svg.startIndex
        while searchStart < svg.endIndex,
              let range = svg.range(of: pattern, options: .regularExpression, range: searchStart..<svg.endIndex) {
            let insideHidden = excluded.contains { $0.lowerBound <= range.lowerBound && range.upperBound <= $0.upperBound }
            if !insideHidden { return range }
            searchStart = range.upperBound
        }
        return nil
    }

    /// Applies the active Code provider's pixel skin onto Clawd's SVG in memory
    /// without altering any pinned asset on disk. Keeps Clawd's exact torso, eyes
    /// and leg proportions while adding pixel cat (Antigravity) or dragon (Codex) traits
    /// across standing, splooted (`clawd-sleeping`, `clawd-error`), clipped (`clawd-aegyo-shy`,
    /// `clawd-idle-reading`, `clawd-about-hero`), and self-animated (`clawd-collapse-sleep`,
    /// `clawd-wake`) animations.
    static func withProviderSkin(_ svg: String, skin: ClawdProviderSkin) -> String {
        guard skin != .plaude else { return svg }
        let bodyHex: String
        let eyeHex: String
        let styleBlock: String
        let backOverlay: String
        let frontOverlay: String
        let splootBackOverlay: String
        let splootFrontOverlay: String

        switch skin {
        case .plaude:
            return svg
        case .antigravityCat:
            bodyHex = "#8568E8"
            eyeHex = "#1B1230"
            styleBlock = """
            <style>
              .ag-cat-tail { transform-origin: 13.5px 11.5px; animation: ag-tail-sway 2.8s infinite ease-in-out; }
              .ag-cat-tail-sploot { transform-origin: 14px 13.5px; animation: ag-tail-sway 3.2s infinite ease-in-out; }
              .ag-prism-spark { animation: ag-spark-pulse 2.2s infinite ease-in-out; }
              .ag-prism-spark-b { animation: ag-spark-pulse 2.2s 1.1s infinite ease-in-out; }
              @keyframes ag-tail-sway { 0%, 100% { transform: rotate(0deg); } 50% { transform: rotate(7deg); } }
              @keyframes ag-spark-pulse { 0%, 100% { opacity: 0.92; } 50% { opacity: 0.25; } }
            </style>
            """
            backOverlay = """
            <g id="plaude-skin-back" class="ag-cat-tail">
              <rect x="13" y="11" width="2" height="1" fill="#6F51D6"/>
              <rect x="15" y="10" width="1" height="2" fill="#7C5CE0"/>
              <rect x="16" y="8" width="1" height="2" fill="#8568E8"/>
              <rect x="15" y="7" width="2" height="1" fill="#A78BFA"/>
              <rect x="15" y="7" width="1" height="1" fill="#7DD3FC"/>
            </g>
            """
            frontOverlay = """
            <g id="plaude-skin-front">
              <rect x="2" y="5" width="3" height="1" fill="#8568E8"/>
              <rect x="2" y="4" width="2" height="1" fill="#8568E8"/>
              <rect x="2" y="3" width="1" height="1" fill="#A78BFA"/>
              <rect x="3" y="5" width="1" height="1" fill="#E9D5FF"/>
              <rect x="10" y="5" width="3" height="1" fill="#8568E8"/>
              <rect x="11" y="4" width="2" height="1" fill="#8568E8"/>
              <rect x="12" y="3" width="1" height="1" fill="#A78BFA"/>
              <rect x="11" y="5" width="1" height="1" fill="#E9D5FF"/>
              <rect x="5" y="6" width="5" height="1" fill="#B69CFF" opacity="0.55"/>
              <rect x="2" y="12" width="11" height="1" fill="#6547C8" opacity="0.45"/>
              <rect x="3" y="10" width="1" height="1" fill="#DDD6FE" opacity="0.65"/>
              <rect x="11" y="10" width="1" height="1" fill="#DDD6FE" opacity="0.65"/>
              <rect class="ag-prism-spark" x="0" y="4" width="1" height="1" fill="#60A5FA"/>
              <rect class="ag-prism-spark-b" x="15" y="4" width="1" height="1" fill="#E879F9"/>
            </g>
            """
            splootBackOverlay = """
            <g id="plaude-skin-back" class="ag-cat-tail-sploot">
              <rect x="14" y="13" width="2" height="1" fill="#6F51D6"/>
              <rect x="16" y="12" width="1" height="2" fill="#7C5CE0"/>
              <rect x="16" y="11" width="1" height="1" fill="#A78BFA"/>
              <rect x="15" y="11" width="1" height="1" fill="#7DD3FC"/>
            </g>
            """
            splootFrontOverlay = """
            <g id="plaude-skin-front">
              <rect x="2" y="9" width="3" height="1" fill="#8568E8"/>
              <rect x="2" y="8" width="2" height="1" fill="#8568E8"/>
              <rect x="2" y="7" width="1" height="1" fill="#A78BFA"/>
              <rect x="3" y="9" width="1" height="1" fill="#E9D5FF"/>
              <rect x="10" y="9" width="3" height="1" fill="#8568E8"/>
              <rect x="11" y="8" width="2" height="1" fill="#8568E8"/>
              <rect x="12" y="7" width="1" height="1" fill="#A78BFA"/>
              <rect x="11" y="9" width="1" height="1" fill="#E9D5FF"/>
              <rect x="5" y="10" width="5" height="1" fill="#B69CFF" opacity="0.55"/>
              <rect x="1" y="14" width="13" height="1" fill="#6547C8" opacity="0.45"/>
              <rect x="2" y="13" width="1" height="1" fill="#DDD6FE" opacity="0.65"/>
              <rect x="12" y="13" width="1" height="1" fill="#DDD6FE" opacity="0.65"/>
              <rect class="ag-prism-spark" x="-1" y="8" width="1" height="1" fill="#60A5FA"/>
              <rect class="ag-prism-spark-b" x="15" y="8" width="1" height="1" fill="#E879F9"/>
            </g>
            """
        case .codexDragon:
            // GPT龙娘 palette on Clawd's exact 15x16 integer pixel grid:
            // crisp snow-pearl body (#EDEFFE), outward-curved ribbed white dragon horns (y=2..5),
            // curling ahoge, high-mounted lavender dragon wings (y=5..8, completely clear of arms at y=9..10),
            // scaled spade-tipped dragon tail (x=13..17, y=10..11), and soulful periwinkle-violet eyes.
            // Never duplicates static legs or uses sub-pixel strokes -> zero ghosting across all animations.
            bodyHex = "#EDEFFE"
            eyeHex = "#5248B2"
            styleBlock = """
            <style>
              .cdx-wing-l { transform-origin: 2px 7px; animation: cdx-flap-l 2.9s infinite ease-in-out; }
              .cdx-wing-r { transform-origin: 13px 7px; animation: cdx-flap-r 2.9s infinite ease-in-out; }
              .cdx-wing-l-sploot { transform-origin: 1px 11px; animation: cdx-flap-l 3.6s infinite ease-in-out; }
              .cdx-wing-r-sploot { transform-origin: 14px 11px; animation: cdx-flap-r 3.6s infinite ease-in-out; }
              .cdx-dragon-tail { transform-origin: 13.5px 11.5px; animation: cdx-tail-wag 3.0s infinite ease-in-out; }
              .cdx-dragon-tail-sploot { transform-origin: 14px 13.5px; animation: cdx-tail-wag 3.4s infinite ease-in-out; }
              .cdx-star-a { animation: cdx-star-pulse 2.3s infinite ease-in-out; }
              .cdx-star-b { animation: cdx-star-pulse 2.3s 1.15s infinite ease-in-out; }
              @keyframes cdx-flap-l { 0%, 100% { transform: rotate(0deg); } 50% { transform: rotate(-6deg); } }
              @keyframes cdx-flap-r { 0%, 100% { transform: rotate(0deg); } 50% { transform: rotate(6deg); } }
              @keyframes cdx-tail-wag { 0%, 100% { transform: rotate(0deg); } 50% { transform: rotate(6deg); } }
              @keyframes cdx-star-pulse { 0%, 100% { opacity: 0.88; } 50% { opacity: 0.22; } }
            </style>
            """
            backOverlay = """
            <g id="plaude-skin-back">
              <g class="cdx-wing-l">
                <rect x="-2" y="5" width="1" height="1" fill="#7A72CE"/>
                <rect x="-1" y="6" width="3" height="1" fill="#8F88DA"/>
                <rect x="-2" y="6" width="1" height="1" fill="#B4ACEA"/>
                <rect x="-1" y="7" width="3" height="1" fill="#CFC9F7"/>
                <rect x="0" y="8" width="2" height="1" fill="#DDD8FA"/>
              </g>
              <g class="cdx-wing-r">
                <rect x="16" y="5" width="1" height="1" fill="#7A72CE"/>
                <rect x="13" y="6" width="3" height="1" fill="#8F88DA"/>
                <rect x="16" y="6" width="1" height="1" fill="#B4ACEA"/>
                <rect x="13" y="7" width="3" height="1" fill="#CFC9F7"/>
                <rect x="13" y="8" width="2" height="1" fill="#DDD8FA"/>
              </g>
              <g class="cdx-dragon-tail">
                <rect x="13" y="11" width="2" height="1" fill="#CFC9F4"/>
                <rect x="15" y="11" width="2" height="1" fill="#EDEFFE"/>
                <rect x="16" y="10" width="1" height="1" fill="#C2BAF0"/>
                <rect x="17" y="10" width="1" height="1" fill="#8C84D6"/>
              </g>
            </g>
            """
            frontOverlay = """
            <g id="plaude-skin-front">
              <rect x="2" y="5" width="2" height="1" fill="#CEC8F2"/>
              <rect x="1" y="4" width="2" height="1" fill="#F5F6FE"/>
              <rect x="2" y="4" width="1" height="1" fill="#BEB7EA"/>
              <rect x="1" y="3" width="1" height="1" fill="#E8E6FA"/>
              <rect x="2" y="2" width="1" height="1" fill="#A79FE2"/>
              <rect x="11" y="5" width="2" height="1" fill="#CEC8F2"/>
              <rect x="12" y="4" width="2" height="1" fill="#F5F6FE"/>
              <rect x="12" y="4" width="1" height="1" fill="#BEB7EA"/>
              <rect x="13" y="3" width="1" height="1" fill="#E8E6FA"/>
              <rect x="12" y="2" width="1" height="1" fill="#A79FE2"/>
              <rect x="7" y="5" width="1" height="1" fill="#F6F7FE"/>
              <rect x="7" y="4" width="1" height="1" fill="#E2DFF8"/>
              <rect x="8" y="4" width="1" height="1" fill="#BDB6EA"/>
              <rect x="4" y="6" width="7" height="1" fill="#FFFFFF" opacity="0.78"/>
              <rect x="2" y="12" width="11" height="1" fill="#C8C1EE" opacity="0.72"/>
              <rect x="3" y="10" width="1" height="1" fill="#D6C6F8" opacity="0.9"/>
              <rect x="11" y="10" width="1" height="1" fill="#D6C6F8" opacity="0.9"/>
              <rect class="cdx-star-a" x="-1" y="3" width="1" height="1" fill="#8FA0FF"/>
              <rect class="cdx-star-b" x="15" y="3" width="1" height="1" fill="#C4B5FD"/>
            </g>
            """
            splootBackOverlay = """
            <g id="plaude-skin-back">
              <g class="cdx-wing-l-sploot">
                <rect x="-2" y="9" width="1" height="1" fill="#7A72CE"/>
                <rect x="-1" y="10" width="2" height="1" fill="#8F88DA"/>
                <rect x="-2" y="10" width="1" height="1" fill="#B4ACEA"/>
                <rect x="-1" y="11" width="2" height="1" fill="#CFC9F7"/>
                <rect x="0" y="12" width="1" height="1" fill="#DDD8FA"/>
              </g>
              <g class="cdx-wing-r-sploot">
                <rect x="16" y="9" width="1" height="1" fill="#7A72CE"/>
                <rect x="14" y="10" width="2" height="1" fill="#8F88DA"/>
                <rect x="16" y="10" width="1" height="1" fill="#B4ACEA"/>
                <rect x="14" y="11" width="2" height="1" fill="#CFC9F7"/>
                <rect x="14" y="12" width="1" height="1" fill="#DDD8FA"/>
              </g>
              <g class="cdx-dragon-tail-sploot">
                <rect x="14" y="13" width="2" height="1" fill="#CFC9F4"/>
                <rect x="16" y="13" width="1" height="1" fill="#EDEFFE"/>
                <rect x="16" y="12" width="1" height="1" fill="#C2BAF0"/>
                <rect x="17" y="12" width="1" height="1" fill="#8C84D6"/>
              </g>
            </g>
            """
            splootFrontOverlay = """
            <g id="plaude-skin-front">
              <rect x="2" y="9" width="2" height="1" fill="#CEC8F2"/>
              <rect x="1" y="8" width="2" height="1" fill="#F5F6FE"/>
              <rect x="2" y="8" width="1" height="1" fill="#BEB7EA"/>
              <rect x="1" y="7" width="1" height="1" fill="#E8E6FA"/>
              <rect x="2" y="6" width="1" height="1" fill="#A79FE2"/>
              <rect x="11" y="9" width="2" height="1" fill="#CEC8F2"/>
              <rect x="12" y="8" width="2" height="1" fill="#F5F6FE"/>
              <rect x="12" y="8" width="1" height="1" fill="#BEB7EA"/>
              <rect x="13" y="7" width="1" height="1" fill="#E8E6FA"/>
              <rect x="12" y="6" width="1" height="1" fill="#A79FE2"/>
              <rect x="7" y="9" width="1" height="1" fill="#F6F7FE"/>
              <rect x="7" y="8" width="1" height="1" fill="#E2DFF8"/>
              <rect x="8" y="8" width="1" height="1" fill="#BDB6EA"/>
              <rect x="4" y="10" width="7" height="1" fill="#FFFFFF" opacity="0.78"/>
              <rect x="1" y="14" width="13" height="1" fill="#C8C1EE" opacity="0.72"/>
              <rect x="2" y="13" width="1" height="1" fill="#D6C6F8" opacity="0.9"/>
              <rect x="12" y="13" width="1" height="1" fill="#D6C6F8" opacity="0.9"/>
              <rect class="cdx-star-a" x="-1" y="7" width="1" height="1" fill="#8FA0FF"/>
              <rect class="cdx-star-b" x="15" y="7" width="1" height="1" fill="#C4B5FD"/>
            </g>
            """
        }

        var result = DesktopClawdPropSkins.apply(svg, skin: skin)
        result = result.replacingOccurrences(of: "#DE886D", with: bodyHex, options: [.caseInsensitive])
        if skin == .codexDragon {
            result = result.replacingOccurrences(of: "#A85A3A", with: "#B8B0E6", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#814B3B", with: "#968ED8", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#D97757", with: "#465AF4", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#FF3D00", with: "#6474FC", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#256891", with: "#465AF4", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#BFEAFF", with: "#A2ACFD", options: [.caseInsensitive])
        } else if skin == .antigravityCat {
            result = result.replacingOccurrences(of: "#A85A3A", with: "#5F45BD", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#814B3B", with: "#4E379E", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#D97757", with: "#7C3AED", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#FF3D00", with: "#A855F7", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#256891", with: "#6D28D9", options: [.caseInsensitive])
            result = result.replacingOccurrences(of: "#BFEAFF", with: "#C4B5FD", options: [.caseInsensitive])
        }
        if result.contains("viewBox=\"0 0 15 16\"") {
            result = result.replacingOccurrences(of: "viewBox=\"0 0 15 16\"", with: "viewBox=\"-2.5 1 21 15\"")
        } else if result.contains("viewBox=\"-2 2 20 16\"") {
            result = result.replacingOccurrences(of: "viewBox=\"-2 2 20 16\"", with: "viewBox=\"-2.5 1.5 21 16.5\"")
        }

        // Preserve any remaining ground shadows (y="15" black rects, regardless of opacity or #000/#000000)
        // before recoloring eyes (including short #000 fills and stroke-drawn smile eyes like clawd-aegyo-shy).
        var protectedShadows: [(sentinel: String, original: String)] = []
        let shadowPattern = "<rect\\b(?=[^>]*\\by=\"15\")(?=[^>]*\\bfill=\"#(?:000000|000)\")[^>]*>"
        var shadowSearch = result.startIndex
        while shadowSearch < result.endIndex,
              let match = result.range(of: shadowPattern, options: .regularExpression, range: shadowSearch..<result.endIndex) {
            let sentinel = "__PLAUDE_SHADOW_\(protectedShadows.count)__"
            protectedShadows.append((sentinel, String(result[match])))
            result.replaceSubrange(match, with: sentinel)
            shadowSearch = result.index(match.lowerBound, offsetBy: sentinel.count)
        }
        result = result.replacingOccurrences(of: "fill=\"#000000\"", with: "fill=\"\(eyeHex)\"", options: [.caseInsensitive])
        result = result.replacingOccurrences(of: "fill=\"#000\"", with: "fill=\"\(eyeHex)\"", options: [.caseInsensitive])
        result = result.replacingOccurrences(of: "fill=\"#10100E\"", with: "fill=\"\(eyeHex)\"", options: [.caseInsensitive])
        result = result.replacingOccurrences(of: "stroke=\"#000000\"", with: "stroke=\"\(eyeHex)\"", options: [.caseInsensitive])
        result = result.replacingOccurrences(of: "stroke=\"#000\"", with: "stroke=\"\(eyeHex)\"", options: [.caseInsensitive])
        for entry in protectedShadows {
            result = result.replacingOccurrences(of: entry.sentinel, with: entry.original)
        }

        if let svgOpenEnd = result.range(of: "<svg\\b[^>]*>", options: .regularExpression) {
            result.insert(contentsOf: styleBlock, at: svgOpenEnd.upperBound)
        }

        // Attach pixel traits around the REAL visible torso (never inside <defs>/<clipPath>/<mask>)
        // so traits inherit breathing, squash, bashful shrink, wake-up, and cursor-follow transforms.
        let excluded = hiddenDefinitionRanges(in: result)
        let standingPatterns = [
            "<rect\\b[^>]*\\bid=\"torso\"[^>]*/>",
            "<rect\\b[^>]*\\bid=\"torso\"[^/>]*></rect>",
            "<rect\\b(?=[^>]*\\bx=\"2\")(?=[^>]*\\by=\"6\")(?=[^>]*\\bwidth=\"11\")(?=[^>]*\\bheight=\"7\")[^>]*/>",
            "<rect\\b(?=[^>]*\\bx=\"2\")(?=[^>]*\\by=\"6\")(?=[^>]*\\bwidth=\"11\")(?=[^>]*\\bheight=\"7\")[^/>]*></rect>"
        ]
        let splootPatterns = [
            "<rect\\b[^>]*\\bid=\"torso-sploot\"[^>]*/>",
            "<rect\\b[^>]*\\bid=\"torso-sploot\"[^/>]*></rect>",
            "<rect\\b(?=[^>]*\\bx=\"1\")(?=[^>]*\\by=\"10\")(?=[^>]*\\bwidth=\"13\")(?=[^>]*\\bheight=\"5\")[^>]*/>",
            "<rect\\b(?=[^>]*\\bx=\"1\")(?=[^>]*\\by=\"10\")(?=[^>]*\\bwidth=\"13\")(?=[^>]*\\bheight=\"5\")[^/>]*></rect>"
        ]

        var matchedRange: Range<String.Index>?
        var isSploot = false
        for pattern in standingPatterns {
            if let match = firstVisibleMatch(in: result, pattern: pattern, excluding: excluded) {
                matchedRange = match
                break
            }
        }
        if matchedRange == nil {
            for pattern in splootPatterns {
                if let match = firstVisibleMatch(in: result, pattern: pattern, excluding: excluded) {
                    matchedRange = match
                    isSploot = true
                    break
                }
            }
        }

        if let match = matchedRange {
            let torsoTag = String(result[match])
            let back = isSploot ? splootBackOverlay : backOverlay
            let front = isSploot ? splootFrontOverlay : frontOverlay
            // If the torso <rect> itself carries a CSS animation class (e.g. `rest-torso` in
            // clawd-collapse-sleep.svg or `once scale-top-left torso-shape` in clawd-wake.svg),
            // lift that animation onto a wrapper <g> anchored at (2,6) so horns/ears/wings/tail
            // deform in lockstep with the melting/waking torso instead of floating in mid-air.
            if let classMatch = torsoTag.range(of: "\\sclass=\"([^\"]+)\"", options: .regularExpression) {
                let attr = String(torsoTag[classMatch])
                let rawClasses = attr
                    .replacingOccurrences(of: "^\\s*class=\"", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "\"$", with: "", options: .regularExpression)
                let cleanedTorso = torsoTag.replacingCharacters(in: classMatch, with: "")
                let tokens = rawClasses.split(separator: " ").map(String.init)
                if tokens.contains("scale-top-left") {
                    let filtered = tokens.filter { $0 != "scale-top-left" }.joined(separator: " ")
                    result.replaceSubrange(match, with: "<g class=\"\(filtered)\" style=\"transform-origin: 2px 6px\">\(back)\(cleanedTorso)\(front)</g>")
                } else {
                    result.replaceSubrange(match, with: "<g class=\"\(rawClasses)\">\(back)\(cleanedTorso)\(front)</g>")
                }
            } else {
                result.replaceSubrange(match, with: back + torsoTag + front)
            }
        }
        return result
    }

    /// Applies the active Code provider skin ONLY to base Clawd assets (never overwriting
    /// bespoke character packs like YukinoUniform / YuiUniform / IrohaUniform).
    static func applyingProviderSkinIfBase(_ svg: String, url: URL, skin: ClawdProviderSkin) -> String {
        guard skin != .plaude, !url.path.contains("/ClawdSkins/") else { return svg }
        return withProviderSkin(svg, skin: skin)
    }

    static func image(_ asset: String, skin: ClawdProviderSkin = .plaude) -> NSImage? {
        image(url: ClawdAssets.directory.appendingPathComponent(asset), skin: skin)
    }
    static func image(url: URL, skin: ClawdProviderSkin = .plaude) -> NSImage? {
        guard let svg = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let prepared = withProviderSkin(withoutGroundPlane(svg), skin: skin)
        return NSImage(data: Data(prepared.utf8))
    }
}

/// Only the unchanged SVG artwork uses macOS WebKit's SVG/CSS/SMIL renderer.
/// Windows, hit testing, menus, text input and permission controls are AppKit.
/// No Electron, upstream renderer shell, remote content or native JS bridge.
final class DesktopClawdArtwork: NSView, WKNavigationDelegate {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private var current: WKWebView?
    private var pending: WKWebView?
    private var fallback: NSImageView?
    private var requested = ""
    private(set) var displayedAsset = ""
    var character: CompanionCallCharacter?
    var providerSkin: ClawdProviderSkin = .plaude
    var onReady: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    var onBodyFrame: (() -> Void)?
    private var sampledBody: CGRect?
    private var samplingBody = false
    private var nativePose = CGAffineTransform.identity
    private var mirrored = false
    var animatedBodyRect: CGRect? {
        guard var rect = sampledBody else { return nil }
        rect = rect.applying(nativePose)
        if mirrored { rect.origin.x = bounds.width-rect.maxX }
        return rect
    }
    private var reduceMotion = false
    private var paused = false
    private var previousEye = CGPoint(x: -100, y: -100)
    private var pulseToken = 0
    private var expression:CompanionExpression?
    private var expressionAt=0.0
    private var appliedExpression=""
    func setCharacter(_ value: CompanionCallCharacter?) {
        guard character != value else { return }
        character = value
        requested = ""
    }
    func setProviderSkin(_ value: ClawdProviderSkin) {
        guard providerSkin != value else { return }
        providerSkin = value
        requested = ""
    }
    func setExpression(_ value:CompanionExpression?) {
        if expression != value { expression=value;expressionAt=ProcessInfo.processInfo.systemUptime }
        applyExpression()
    }
    private func applyExpression() {
        let key=expression?.rawValue ?? "none"
        guard current != nil,pending == nil,appliedExpression != key else { return }
        let wasApplied = !appliedExpression.isEmpty && appliedExpression != "none"
        appliedExpression=key
        guard expression != nil || wasApplied else { return }
        let face=expression?.asset.map { ClawdAssets.directory.appendingPathComponent($0) }
        if let script=ClawdExpressionScript.make(face:face,reduced:reduceMotion,elapsed:max(0,ProcessInfo.processInfo.systemUptime-expressionAt)) { current?.evaluateJavaScript(script,completionHandler:nil) }
    }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setMirrored(_ value: Bool) {
        mirrored = value
        updateMirror()
    }
    override func layout() {
        super.layout()
        updateMirror()
    }
    private func updateMirror() {
        // AppKit's backing layer anchors at (0, 0). A bare scale(-1, 1)
        // moves the entire picture outside its window when walking left.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.setAffineTransform(mirrored ? CGAffineTransform(a:-1,b:0,c:0,d:1,tx:bounds.width,ty:0) : .identity)
        CATransaction.commit()
    }

    func display(_ asset: String, reduced: Bool) {
        let effectiveSkin: ClawdProviderSkin = character == nil ? providerSkin : .plaude
        let key = asset + ":" + (character?.rawValue ?? "clawd") + ":" + effectiveSkin.rawValue + (reduced ? ":reduced" : "")
        guard requested != key else { return }
        guard asset == URL(fileURLWithPath: asset).lastPathComponent, asset.hasSuffix(".svg") else { onFailure?(asset); return }
        let sourceURL = character?.artwork(asset) ?? ClawdAssets.directory.appendingPathComponent(asset)
        guard let source = try? String(contentsOf: sourceURL, encoding: .utf8) else { onFailure?(asset); return }
        let svg = ClawdArtworkSource.withProviderSkin(ClawdArtworkSource.withoutGroundPlane(source), skin: effectiveSkin)
        requested = key; reduceMotion = reduced
        pending?.navigationDelegate = nil; pending?.stopLoading(); pending?.removeFromSuperview()
        if current == nil, fallback == nil {
            let still = NSImageView(frame: bounds)
            still.image = ClawdArtworkSource.image(url: character?.artwork("clawd-static-base.svg") ?? ClawdAssets.directory.appendingPathComponent("clawd-static-base.svg"), skin: effectiveSkin)
            still.imageScaling = .scaleProportionallyUpOrDown
            still.frame = CGRect(x: bounds.width / 3, y: bounds.height * 31 / 45, width: bounds.width / 3, height: bounds.height * 10 / 45)
            addSubview(still); fallback = still
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // Page scripts are blocked by CSP; only fixed host-side eye/pause code
        // runs through evaluateJavaScript. Artwork cannot access the app store.
        let web = WKWebView(frame: bounds, configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.setAccessibilityElement(false); web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self; web.alphaValue = 0
        web.identifier = NSUserInterfaceItemIdentifier(asset)
        addSubview(web); pending = web
        let still = reduced ? "svg *{animation-play-state:paused!important;transition:none!important}" : ""
        web.loadHTMLString("""
        <!doctype html><html><head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; script-src 'none'; connect-src 'none'; object-src 'none'; frame-src 'none'; base-uri 'none'; form-action 'none'"><style>html,body{margin:0;width:100%;height:100%;overflow:hidden;background:transparent;pointer-events:none}svg{width:100%;height:100%;image-rendering:pixelated}\(still)</style></head><body>\(svg)</body></html>
        """, baseURL: nil)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === pending else { return }
        let old = current, still = fallback
        let previousAsset = displayedAsset
        current = webView; pending = nil; fallback = nil
        appliedExpression="";applyExpression()
        displayedAsset = webView.identifier?.rawValue ?? ""; previousEye = CGPoint(x: -100, y: -100)
        // Keep the visible torso through the crossfade. The new document's
        // first measurement replaces it; an empty intermediate anchor would
        // briefly send attached chrome back to the static hit-box geometry.
        setPaused(paused, force: true)
        sampleBodyFrame()
        NSAnimationContext.runAnimationGroup { context in
            let oldWasIdle = Self.isIdleArtwork(previousAsset)
            let newIsIdle = Self.isIdleArtwork(displayedAsset)
            // Longer crossfades soften only the newly expanded idle-to-idle
            // rotations; reactions and work states keep their crisp timing.
            context.duration = reduceMotion ? 0 : (oldWasIdle && newIsIdle ? 0.28 : 0.12)
            webView.animator().alphaValue = 1; old?.animator().alphaValue = 0; still?.animator().alphaValue = 0
        } completionHandler: { old?.stopLoading(); old?.removeFromSuperview(); still?.removeFromSuperview() }
        onReady?(displayedAsset)
    }
    private static func isIdleArtwork(_ asset: String) -> Bool {
        asset == "clawd-idle-follow.svg" || ClawdIdleRoutine.assets.contains(asset)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(webView) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === current || webView === pending else { return }
        let failedAsset=webView.identifier?.rawValue ?? displayedAsset
        pending?.navigationDelegate=nil;pending?.stopLoading();pending?.removeFromSuperview();pending=nil
        current?.stopLoading();current?.removeFromSuperview();current=nil
        requested = "";revealStaticFallback();onFailure?(failedAsset)
    }
    private func failed(_ web: WKWebView) {
        guard web === pending else { return }
        let failedAsset=web.identifier?.rawValue ?? ""
        pending = nil; web.removeFromSuperview(); requested = ""
        if current == nil { revealStaticFallback() }
        onFailure?(failedAsset)
    }
    private func revealStaticFallback() {
        let still=fallback ?? NSImageView(frame:bounds)
        still.image=ClawdArtworkSource.image("clawd-static-base.svg", skin: providerSkin)
        still.imageScaling = .scaleProportionallyUpOrDown
        still.frame=CGRect(x:bounds.width/3,y:bounds.height*31/45,width:bounds.width/3,height:bounds.height*10/45)
        if still.superview == nil { addSubview(still) }
        still.alphaValue=1;fallback=still;displayedAsset=""
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
    func setPaused(_ value: Bool, force: Bool = false) {
        guard force || value != paused else { return }; paused = value
        let stop = value || reduceMotion
        current?.evaluateJavaScript("document.getAnimations().forEach(a=>a.\(stop ? "pause" : "play")());document.querySelector('svg')?.\(stop ? "pauseAnimations" : "unpauseAnimations")?.()", completionHandler: nil)
    }
    /// Read the live SVG transform, rather than reimplementing its bounce curves
    /// in Swift. Host-only JavaScript; artwork still has no native bridge.
    func sampleBodyFrame() {
        guard !samplingBody, let web = current else { return }
        samplingBody = true
        web.evaluateJavaScript("""
        (()=>{const svg=document.querySelector('svg');if(!svg)return null;
        let nodes=[...svg.querySelectorAll('#body-color-group,#torso,#accessory-anchor')];
        let nodesQuery = '[fill="#DE886D"],[fill="#de886d"],[fill="#8568E8"],[fill="#EDEFFE"]';
        if(!nodes.length)nodes=[...svg.querySelectorAll(nodesQuery)];
        const boxes=nodes.map(n=>n.getBoundingClientRect()).filter(r=>r.width>0&&r.height>0);
        if(!boxes.length)return null;
        const x=Math.min(...boxes.map(r=>r.left)),y=Math.min(...boxes.map(r=>r.top));
        return {x,y,width:Math.max(...boxes.map(r=>r.right))-x,height:Math.max(...boxes.map(r=>r.bottom))-y};})()
        """) { [weak self, weak web] value, _ in
            guard let self else { return }; self.samplingBody = false
            guard web === self.current, let data = value as? [String:Double],
                  let x=data["x"],let y=data["y"],let w=data["width"],let h=data["height"],
                  [x,y,w,h].allSatisfy(\.isFinite),w>0,h>0,w<=self.bounds.width*2,h<=self.bounds.height*2 else { return }
            let rect=CGRect(x:x,y:y,width:w,height:h)
            if self.sampledBody != rect { self.sampledBody=rect;self.onBodyFrame?() }
        }
    }
    func look(toward delta: CGPoint, enabled: Bool) {
        guard !reduceMotion, !paused, current != nil else { return }
        let length = hypot(delta.x, delta.y), amount = min(length, 120) / 120 * 3
        let target = enabled && length > 0 ? CGPoint(x: delta.x / length * amount, y: delta.y / length * amount) : .zero
        let p = previousEye.x == -100 ? target : CGPoint(x: previousEye.x + (target.x-previousEye.x)*0.35, y: previousEye.y + (target.y-previousEye.y)*0.35)
        guard previousEye.x == -100 || hypot(p.x-previousEye.x, p.y-previousEye.y) > 0.015 else { return }
        previousEye = p
        let bx = (p.x * 0.33 * 2).rounded() / 2, by = (p.y * 0.33 * 2).rounded() / 2
        // Same ids and half-pixel body quantization as
        // renderer.js applyEyeMove in the pinned upstream revision.
        current?.evaluateJavaScript("""
        (()=>{const set=(id,t)=>document.getElementById(id)?.setAttribute('transform',t);set('eyes-js','translate(\(p.x),\(p.y))');set('eyes-doze','translate(\(p.x),\(p.y))');set('body-js','translate(\(bx),\(by))')})()
        """, completionHandler: nil)
    }
    func stop() {
        pose(tilt: 0)
        for view in [current, pending].compactMap({ $0 }) { view.navigationDelegate = nil; view.stopLoading(); view.removeFromSuperview() }
        current = nil; pending = nil; requested = ""; displayedAsset = ""; sampledBody = nil; samplingBody = false
        fallback?.removeFromSuperview(); fallback=nil
        setMirrored(false)
    }
    func materialPoint(at point:CGPoint)->CGPoint {
        let visible=mirrored ? CGPoint(x:bounds.width-point.x,y:point.y):point
        return visible.applying(nativePose.inverted())
    }
    func displacement(of point:CGPoint,from reference:CGPoint)->CGPoint {
        var posed=point.applying(nativePose)
        if mirrored { posed.x=bounds.width-posed.x }
        return CGPoint(x:posed.x-reference.x,y:posed.y-reference.y)
    }
    func pose(tilt: CGFloat, lift: CGFloat = 0, drift: CGFloat = 0, scaleX: CGFloat = 1, scaleY: CGFloat = 1, grounded: Bool = false, notifyBodyFrame:Bool=true) {
        wantsLayer = true
        let center = CGPoint(x: bounds.midX, y: grounded ? bounds.height * 8 / 9 : bounds.midY)
        nativePose = CGAffineTransform(translationX:center.x+drift,y:center.y-lift).rotated(by:tilt * .pi/180).scaledBy(x:scaleX,y:scaleY).translatedBy(x:-center.x,y:-center.y)
        var t = CATransform3DMakeTranslation(center.x+drift, center.y-lift, 0)
        t = CATransform3DRotate(t, tilt * .pi / 180, 0, 0, 1)
        t = CATransform3DScale(t, scaleX, scaleY, 1)
        layer?.sublayerTransform = CATransform3DTranslate(t, -center.x, -center.y, 0)
        if notifyBodyFrame { onBodyFrame?() }
    }
    func pulse() {
        pulseToken += 1; let token = pulseToken
        pose(tilt: 0, lift: 1)
        DispatchQueue.main.asyncAfter(deadline: .now()+0.06) { [weak self] in
            guard let self, self.pulseToken == token else { return }; self.pose(tilt: 0)
        }
    }
}
