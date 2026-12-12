import SwiftUI
import AppKit
import ImageIO
import PiKit

enum ClaudeActivityPhase: Equatable { case waiting, streaming, done }

@MainActor final class TurnMarkClock: ObservableObject {
    @Published private(set) var mode = TurnMarkPlayback.Mode.spark
    private var playback = TurnMarkPlayback(timings: OfficialSparkCache.timings, at: ProcessInfo.processInfo.systemUptime)
    func setMode(_ next: TurnMarkPlayback.Mode) {
        guard next != mode else { return }
        playback.setMode(next, at: ProcessInfo.processInfo.systemUptime); mode = next
    }
    func frame() -> CGImage? {
        guard let frame = playback.frame(at: ProcessInfo.processInfo.systemUptime) else { return nil }
        return OfficialSparkCache.frame(frame)
    }
}

/// Standalone loading marks. Conversation marks share a clock owned by the complete turn.
struct ClaudeActivity: View {
    var phase: ClaudeActivityPhase
    var size: CGFloat = 28
    @StateObject private var clock = TurnMarkClock()
    var body: some View {
        TurnActivityMark(clock: clock, size: size)
            .onAppear { update() }.onChange(of: phase) { _, _ in update() }
    }
    private func update() { clock.setMode(phase == .waiting ? .spark : phase == .streaming ? .nodes : .settled) }
}

struct TurnActivityMark: View {
    @ObservedObject var clock: TurnMarkClock
    var size: CGFloat = 20
    var visible = true
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion || !visible || clock.mode == .settled)) { _ in
            Group {
                if !reduceMotion, clock.mode != .settled, let frame = clock.frame() {
                    Image(decorative: frame, scale: 1).resizable().interpolation(.high).scaledToFit()
                } else { OfficialSpark(size: size) }
            }.frame(width: size, height: size)
                // Sprite frames must never inherit layout/collapse cross-fades from an ancestor.
                .transaction { $0.animation = nil }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct OfficialSpark: View {
    var size: CGFloat = 32
    var body: some View {
        if let image = OfficialSparkCache.idle {
            Image(nsImage: image).resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

@MainActor enum OfficialSparkCache {
    static let root = ReferenceAssets.url("native/Activity")
    static let idle = NSImage(contentsOf: root.appendingPathComponent("official-spark.svg"))
    static let timings = (try? JSONDecoder().decode([String: TurnMarkPlayback.Timing].self, from: Data(contentsOf: root.appendingPathComponent("TurnStatus/manifest.json")))) ?? [:]
    static var sheets: [String: [CGImage]] = [:]
    static func frame(_ frame: TurnMarkPlayback.Frame) -> CGImage? {
        if sheets[frame.sheet] == nil {
            let url = root.appendingPathComponent("TurnStatus/\(frame.sheet).png")
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
               let timing = timings[frame.sheet], timing.frameCount > 0 {
                let height = image.height / timing.frameCount
                sheets[frame.sheet] = (0..<timing.frameCount).compactMap {
                    image.cropping(to: CGRect(x: 0, y: $0 * height, width: image.width, height: height))
                }
            } else { sheets[frame.sheet] = [] }
        }
        let frames = sheets[frame.sheet] ?? []
        return frames.indices.contains(frame.index) ? frames[frame.index] : nil
    }
}

struct ThinkingShimmer: View {
    let text: String
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3) / 3
            let progress = ReferenceMotion.shimmer(phase)
            let position = 5.0 / 6.0 - progress * 2.0 / 3.0
            let ink = Theme.adaptive(0x52514e, 0x898781)
            Text(text).foregroundStyle(ink).overlay {
                if !reduceMotion {
                    GeometryReader { geometry in
                        // CDS secondary: 120deg, 30% base ink + 70% white.
                        let width = geometry.size.width * 4
                        let height = max(1, geometry.size.height)
                        let length = width * sqrt(3) / 2 + height / 2
                        let dx = sqrt(3) / 2 * length / 2
                        let dy = length / 4
                        LinearGradient(stops: [
                            .init(color: ink, location: 0.375),
                            .init(color: Theme.adaptive(0xcbcbca, 0xdcdbd9), location: 0.5),
                            .init(color: ink, location: 0.625)
                        ], startPoint: UnitPoint(x: 0.5 - dx / width, y: 0.5 - dy / height),
                           endPoint: UnitPoint(x: 0.5 + dx / width, y: 0.5 + dy / height))
                            .frame(width: geometry.size.width * 4).offset(x: -geometry.size.width * 3 * position)
                    }.mask(Text(text))
                }
            }.transaction { $0.animation = nil }
        }
    }
}

/// Original sprite strips with timing and scale appropriate to the host.
struct SparkLoadingView: View {
    enum Variant {
        case classic, region, inline, action

        var hasChoreography: Bool { self == .classic || self == .region }
        var activeStrip: String { self == .action ? "writing" : "thinking" }
    }

    var active = true
    var label = "正在加载"
    var size: CGFloat = 36
    var fillsRegion = false
    var tint: Color?
    var delay: Double = 0.12
    var variant: Variant = .classic
    var onFinished: () -> Void = {}
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var presented = false
    @ViewState private var phase = "entrance"
    @ViewState private var started = Date.now
    private var color: Color { tint ?? (variant == .inline ? Theme.secondary : Theme.clay) }
    var body: some View {
        ZStack {
            if presented {
                TimelineView(.animation(minimumInterval: variant.hasChoreography ? 1.0/30 : 1.0/15, paused: reduced)) { context in
                    let elapsed = max(0,context.date.timeIntervalSince(started))
                    let entrance = ClassicLoadingAssets.duration("entrance")
                    let entered = phase == "entrance" && elapsed >= entrance
                    let current = !variant.hasChoreography || entered ? variant.activeStrip : phase
                    let time = entered ? elapsed - entrance : elapsed
                    Group {
                        if reduced {
                            color.mask { OfficialSpark(size:size) }
                        } else if let frame = ClassicLoadingAssets.frame(current,at:time) {
                            Image(decorative:frame,scale:1).resizable().renderingMode(.template).interpolation(.high).foregroundStyle(color)
                        } else { OfficialSpark(size:size) }
                    }.frame(width:size,height:size)
                        .transaction { $0.animation = nil }
                }.frame(width:size,height:size).clipped(antialiased:true)
                    .scaleEffect(phase == "exit" && !reduced ? 0.92 : 1)
                    .animation(reduced ? nil : .easeOut(duration: 0.24), value: phase == "exit")
                    .transition(reduced ? .opacity : .opacity.combined(with:.scale(scale:0.96)))
                    .accessibilityElement(children:.ignore)
                    .accessibilityLabel(InterfaceLanguage.text(label))
            }
        }.frame(maxWidth:fillsRegion ? .infinity : nil,maxHeight:fillsRegion ? .infinity : nil)
            .allowsHitTesting(false)
            .task(id:active) {
                if active {
                    if presented {
                        if phase == "exit" { phase = "entrance"; started = .now }
                        return
                    }
                    if delay > 0 { do { try await Task.sleep(for:.seconds(delay)) } catch { return } }
                    guard !Task.isCancelled else { return }
                    phase = variant.hasChoreography ? "entrance" : variant.activeStrip; started = .now
                    withAnimation(reduced ? nil : .easeOut(duration:0.12)) { presented = true }
                } else {
                    if presented && variant.hasChoreography {
                        // Finish unfolding before playing the original closing strip. Fading
                        // at the start of exit concealed most of the actual contraction.
                        if !reduced && phase == "entrance" {
                            let remaining = ClassicLoadingAssets.duration("entrance") - Date.now.timeIntervalSince(started)
                            if remaining > 0 { do { try await Task.sleep(for:.seconds(remaining)) } catch { return } }
                        }
                        guard !Task.isCancelled else { return }
                        phase = "exit"; started = .now
                        if !reduced { do { try await Task.sleep(for:.milliseconds(Int(ClassicLoadingAssets.duration("exit")*1000))) } catch { return } }
                        guard !Task.isCancelled else { return }
                    }
                    presented = false
                    onFinished()
                }
            }
    }
}

/// A loading region keeps the real content mounted. Its state enables input
/// independently of the closing sprite and leaves the toolbar outside.
struct LoadingContentRegion<Content: View>: View {
    var active: Bool
    var label = "正在加载"
    @ViewBuilder var content: () -> Content
    @Environment(\.plaudeReduceMotion) private var reduced

    var body: some View {
        ZStack {
            content()
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .opacity(active ? 0 : 1)
                .offset(y: active && !reduced ? 6 : 0)
                .allowsHitTesting(!active)
                .accessibilityHidden(active)
                .disabled(active)
                .animation(reduced ? nil : .easeOut(duration: active ? 0.12 : 0.18), value: active)
            SparkLoadingView(active:active,label:label,size:48,fillsRegion:true,variant:.region)
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .clipped()
    }
}

@MainActor enum ClassicLoadingAssets {
    struct Timing: Decodable { let frameCount: Int, speed: Double }
    static let root = ReferenceAssets.url("native/Activity/Classic")
    static let timings = (try? JSONDecoder().decode([String:Timing].self,from:Data(contentsOf:root.appendingPathComponent("manifest.json")))) ?? [:]
    static var sheets: [String:[CGImage]] = [:]
    static func duration(_ state: String) -> Double { guard let timing = timings[state] else { return 0.42 }; return Double(timing.frameCount)*timing.speed/1000 }
    static func frame(_ state: String, at elapsed: Double) -> CGImage? {
        guard let timing = timings[state],timing.frameCount > 0 else { return nil }
        if sheets[state] == nil {
            if let image = NSImage(contentsOf: root.appendingPathComponent(state + ".svg")) {
                let scale: CGFloat = 3
                let pixelWidth = max(1, Int((image.size.width * scale).rounded()))
                let pixelHeight = max(1, Int((image.size.height * scale).rounded()))
                let strip: CGImage? = {
                    guard let rep = NSBitmapImageRep(
                        bitmapDataPlanes: nil,
                        pixelsWide: pixelWidth,
                        pixelsHigh: pixelHeight,
                        bitsPerSample: 8,
                        samplesPerPixel: 4,
                        hasAlpha: true,
                        isPlanar: false,
                        colorSpaceName: .deviceRGB,
                        bytesPerRow: 0,
                        bitsPerPixel: 0
                    ) else { return image.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                    rep.size = image.size
                    NSGraphicsContext.saveGraphicsState()
                    if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                        ctx.imageInterpolation = .high
                        NSGraphicsContext.current = ctx
                        image.draw(in: NSRect(origin: .zero, size: image.size), from: .zero, operation: .copy, fraction: 1)
                    }
                    NSGraphicsContext.restoreGraphicsState()
                    return rep.cgImage
                }()
                if let strip {
                    let height = strip.height / timing.frameCount
                    sheets[state] = (0..<timing.frameCount).compactMap { strip.cropping(to: CGRect(x: 0, y: $0 * height, width: strip.width, height: height)) }
                } else { sheets[state] = [] }
            } else { sheets[state] = [] }
        }
        let frames = sheets[state] ?? []
        let tick = Int(max(0,elapsed)*1000/timing.speed)
        let index = state == "thinking" || state == "writing" ? tick%timing.frameCount : min(timing.frameCount-1,tick)
        return frames.indices.contains(index) ? frames[index] : nil
    }
}
