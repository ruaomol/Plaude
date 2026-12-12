import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class GroupFixture: ObservableObject {
    @Published var expanded = false
    @Published var working = false
    let members: [BotCoworker] = ["none", "wizard", "hard", "fedora", "crown", "headphones"].enumerated().map { i, shape in
        BotCoworker(.object(["id": .string("figure-\(i)"), "name": .string("成员 \(i + 1)"), "avatarShape": .string(shape)]))
    }
}
private struct GroupGallery: View {
    @ObservedObject var fixture: GroupFixture
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bot · 群聊头像").font(Theme.sans(17, weight: .medium))
            HStack(spacing: 16) {
                ForEach(2...6, id: \.self) { count in
                    VStack(spacing: 12) {
                        BotGroupAvatarView(members: Array(fixture.members.prefix(count)), working: fixture.working,
                            expanded: fixture.expanded, maxMembers: 6).frame(width: 114, height: 114)
                        Text("\(count) 位同事").font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                    }
                }
                VStack(spacing: 12) {
                    BotGroupAvatarView(members: fixture.members, working: fixture.working,
                        expanded: fixture.expanded).frame(width: 48, height: 48)
                    BotGroupAvatarView(members: fixture.members, working: fixture.working,
                        expanded: fixture.expanded).frame(width: 44, height: 44)
                    BotGroupAvatarView(members: fixture.members, working: fixture.working,
                        expanded: fixture.expanded).frame(width: 28, height: 28)
                }
            }
        }.padding(26).background(Theme.canvas).environment(\.plaudeReduceMotion, false)
    }
}
@main struct BotGroupChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }
        app.run()
    }
    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Artifacts/bot-clawd-1.0.1")
        let frames = folder.appendingPathComponent("group-frames"); try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        let fixture = GroupFixture(), host = NSHostingView(rootView: GroupGallery(fixture: GroupFixture()))
        host.rootView = GroupGallery(fixture: fixture)
        let window = NSWindow(contentRect: .init(x: 80, y: 100, width: 750, height: 245), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.appearance = NSAppearance(named: .aqua); window.orderBack(nil)
        defer { window.orderOut(nil) }
        @MainActor func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        @MainActor func wait(_ check: () async throws -> Bool) async throws {
            for _ in 0..<160 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(30)) }
            throw RPCError("Group renderer did not become ready")
        }
        try await wait {
            let webs = all(host).compactMap { $0 as? WKWebView }; guard webs.count == 8 else { return false }
            for web in webs {
                if (try? await web.evaluateJavaScript("!!window.plaudeBot?.svg?.dataset.memberCount && !window.plaudeBot.svg.hasAttribute('visibility')")) as? Bool != true { return false }
            }
            return true
        }
        let webs = all(host).compactMap { $0 as? WKWebView }
        var portraits: [String] = []
        for web in webs {
            guard let node = try await web.evaluateJavaScript("""
                (() => {
                  const group = window.fixtureGroup = window.plaudeBot.svg;
                  const members = Array.from(group.querySelectorAll('[data-member-id]'));
                  window.fixtureMembers = new Map(members.map(part => [part.dataset.memberId, part]));
                  return {
                    rosterCount: Number(group.dataset.rosterCount), memberCount: Number(group.dataset.memberCount),
                    accessories: Object.fromEntries(members.map(member => [member.dataset.memberId, member.dataset.memberAccessory])),
                    extraArt: Array.from(group.querySelectorAll('path,image,rect,circle,ellipse,polygon')).some(part => !part.closest('[data-member-id]'))
                  };
                })()
                """) as? [String: Any], let accessories = node["accessories"] as? [String: String],
                let rosterCount = node["rosterCount"] as? Int, let memberCount = node["memberCount"] as? Int,
                node["extraArt"] as? Bool == false,
                accessories == Dictionary(uniqueKeysWithValues: fixture.members.prefix(memberCount).map { ($0.id, $0.avatarShape) }) else {
                throw RPCError("Native group portrait added outside artwork or lost original coworker accessories")
            }
            portraits.append("\(Int(web.bounds.width)):\(rosterCount):\(memberCount)")
        }
        let expected = (2...6).map { "114:\($0):\($0)" } + ["48:6:4", "44:6:3", "28:6:2"]
        guard portraits.sorted() == expected.sorted() else { throw RPCError("Unexpected native portrait variants: \(portraits)") }
        var geometryProblems = Set<String>()
        @MainActor func checkGeometry() async throws {
            for web in webs {
                let problem = try await web.evaluateJavaScript("""
                    (() => {
                      const group = window.plaudeBot.svg;
                      if (group !== fixtureGroup || group.outerHTML.includes('NaN')) return 'unstable SVG';
                      const parts = Array.from(group.querySelectorAll('[data-member-id]'));
                      if (parts.length !== fixtureMembers.size || !parts.every(part => fixtureMembers.get(part.dataset.memberId) === part)) return 'unstable coworker SVG';
                      const frame = fixtureGroup.getBoundingClientRect();
                      const boxes = parts.map(part => part.getBoundingClientRect());
                      const outside = boxes.flatMap((a, i) => {
                        return a.width > 8 && a.height > 8 &&
                        a.left >= frame.left - 1 && a.right <= frame.right + 1 &&
                        a.top >= frame.top - 1 && a.bottom <= frame.bottom + 1
                            ? [] : [{part: parts[i].dataset.memberId, rect: a.toJSON()}];
                      });
                      const touching = boxes.some((a, i) => boxes.slice(i + 1).some(b =>
                        Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
                        Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 1));
                      const centerX = (Math.min(...boxes.map(b => b.left)) + Math.max(...boxes.map(b => b.right))) / 2;
                      const centerY = (Math.min(...boxes.map(b => b.top)) + Math.max(...boxes.map(b => b.bottom))) / 2;
                      const centered = Math.abs(centerX - frame.left - frame.width / 2) <= frame.width * 0.16 &&
                        Math.abs(centerY - frame.top - frame.height / 2) <= frame.height * 0.16;
                      return outside.length || !touching || !centered
                        ? JSON.stringify({roster: group.dataset.rosterCount, frame: frame.toJSON(), outside, touching, centered}) : '';
                    })()
                    """) as? String ?? "missing SVG geometry"
                if !problem.isEmpty { geometryProblems.insert(problem) }
            }
        }
        @MainActor func capture(_ url: URL) throws {
            host.layoutSubtreeIfNeeded(); let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap); try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        }
        @MainActor func paintedSamples(in sample: NSImage) -> Int {
            let image = NSBitmapImageRep(data: sample.tiffRepresentation!)!
            return stride(from: 0, to: image.pixelsHigh, by: 3).reduce(0) { count, y in
                count + stride(from: 0, to: image.pixelsWide, by: 3).filter { x in
                    guard let rgb = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return rgb.alphaComponent > 0.5 && max(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) - min(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) > 0.15
                }.count
            }
        }
        window.orderFront(nil)
        let wideWeb = webs.max { $0.bounds.width < $1.bounds.width }!
        let compactWeb = webs.min { $0.bounds.width < $1.bounds.width }!
        try await wait { paintedSamples(in: try await wideWeb.takeSnapshot(configuration: nil)) > 30 }
        for web in webs { _ = try await web.takeSnapshot(configuration: nil) }
        try capture(folder.appendingPathComponent("group-avatars-light.png"))
        try await checkGeometry()
        let coloredPixels = paintedSamples(in: try await wideWeb.takeSnapshot(configuration: nil))
        let compactPixels = paintedSamples(in: try await compactWeb.takeSnapshot(configuration: nil))
        precondition(coloredPixels > 30 && compactPixels > 4, "Large or compact coworker cluster did not paint")
        for frame in 0..<40 {
            if frame == 0 { fixture.expanded = true }
            if frame == 12 { fixture.working = true }
            if frame == 26 { fixture.working = false; fixture.expanded = false }
            try await Task.sleep(for: .milliseconds(50)); try capture(frames.appendingPathComponent(String(format: "%03d.png", frame)))
            if [6, 20, 29, 39].contains(frame) { try await checkGeometry() }
        }
        window.appearance = NSAppearance(named: .darkAqua)
        window.displayIfNeeded()
        try await wait { paintedSamples(in: try await wideWeb.takeSnapshot(configuration: nil)) > 30 }
        for web in webs { _ = try await web.takeSnapshot(configuration: nil) }
        try await checkGeometry()
        try capture(folder.appendingPathComponent("group-avatars-dark.png"))
        guard geometryProblems.isEmpty else { throw RPCError("Group geometry: " + geometryProblems.sorted().joined(separator: "\n")) }
        let result: [String: Any] = ["passed":true,"portraits":portraits.sorted(),"paintedSamples":coloredPixels,"compactPaintedSamples":compactPixels,
            "retainedMembers":true,"continuousHoverAndWorkingTransition":true,"sameDocument":true,"clipping":false,"tightOverlap":true,"extraArt":false,"frames":40,
            "scope":"Production native renderer with explicit presentation fixtures"]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("group-renderer.json"))
        print("PASS: native compact and spacious Clawd coworker clusters in light/dark with overlap, centered geometry and retained figures")
    }
}
