import AppKit

@main struct WindowRecognitionFeedbackCheck {
    @MainActor static func main() throws {
        func row(_ id: Int, _ shown: Bool = true, _ alpha: Double = 1) -> [String: Any] {
            [kCGWindowOwnerPID as String: 40, kCGWindowLayer as String: 0, kCGWindowNumber as String: id,
             kCGWindowIsOnscreen as String: shown, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: CGRect(x: 20, y: 40, width: 340, height: 300).dictionaryRepresentation]
        }
        precondition(DesktopWindowFeedback.frontWindow(in: [row(2), row(1)], pid: 40)?.id == 2)
        precondition(DesktopWindowFeedback.frontWindow(in: [row(2, false), row(1)], pid: 40)?.id == 1)
        precondition(DesktopWindowFeedback.frontWindow(in: [row(1, true, 0)], pid: 40) == nil)
        precondition(DesktopWindowFeedback.frontWindow(in: [row(1)], pid: 41) == nil)
        precondition(DesktopWindowFeedback.frontWindow(in: [], pid: 40) == nil)
        var motion = DesktopWindowHaloMotion()
        motion.activate(at: 0, sameWindow: false, reduceMotion: false)
        precondition(motion.sample(at: 0, reduceMotion: false).visibility == 0)
        precondition(motion.sample(at: 0.10, reduceMotion: false).needsFrames)
        precondition(!motion.sample(at: 0.64, reduceMotion: false).needsFrames)
        motion.triggerPulse(angle: 0, at: 0.65)
        precondition(motion.sample(at: 0.72, reduceMotion: false).needsFrames)
        precondition(!motion.sample(at: 0.97, reduceMotion: false).needsFrames)
        motion.finishGracefully(at: 0.99, reduceMotion: false)
        let fade = motion.advance(at: 1.17, reduceMotion: false).visibility
        precondition(fade > 0 && fade < 1)
        motion.activate(at: 1.17, sameWindow: true, reduceMotion: false)
        precondition(abs(motion.sample(at: 1.17, reduceMotion: false).visibility - fade) < 0.01)
        precondition(!motion.sample(at: 1.50, reduceMotion: false).needsFrames)
        motion.beginDissolve(at: 1.60, reduceMotion: false)
        precondition(!motion.advance(at: 1.84, reduceMotion: false).isVisible)

        motion.activate(at: 2, sameWindow: false, reduceMotion: true)
        motion.triggerPulse(angle: 0, at: 2.20)
        let reduced = motion.sample(at: 2.24, reduceMotion: true)
        precondition(!reduced.needsFrames && reduced.pulseStrength == 0)

        let window = CGSize(width: 440, height: 300)
        func render(_ age: Float, motion: Float = 1, pulse: Float = 0, visibility: Float = 1) -> NSBitmapImageRep {
            guard let image = DesktopWindowFeedback.renderDiagnosticImage(windowSize: window, age: age,
                visibility: visibility, motion: motion, pulseAge: 0.22, pulseAngle: 0, pulseStrength: pulse),
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                fatalError("Native Metal pipeline did not render")
            }
            return NSBitmapImageRep(cgImage: cg)
        }
        let opening = render(0.20)
        let crossing = render(0.36)
        let settled = render(0.65)
        let held = render(4.0)
        let action = render(0.65, pulse: 1)
        let reducedAction = render(0.20, motion: 0, pulse: 1)
        let reducedRest = render(0.65, motion: 0)
        func alpha(_ image: NSBitmapImageRep, _ x: Double, _ y: Double) -> CGFloat {
            image.colorAt(x: Int(x * Double(image.pixelsWide)), y: Int(y * Double(image.pixelsHigh)))?.alphaComponent ?? 0
        }
        for frame in [opening, crossing] {
            let samples = (12...88).flatMap { y in
                (12...88).map { x in alpha(frame, Double(x) / 100, Double(y) / 100) }
            }
            let peak = samples.max() ?? 0
            precondition(peak > 0.04 && peak < 0.095, "The sweep must be visible and stay behind a low opacity cap")
        }
        let candidates = [(0.32, 0.32), (0.32, 0.68), (0.68, 0.32), (0.68, 0.68)]
        let shift = candidates.map { abs(alpha(opening, $0.0, $0.1) - alpha(crossing, $0.0, $0.1)) }.max() ?? 0
        precondition(shift > 0.04, "The short band must travel across the content, not just pulse in place")
        for image in [settled, held, action, reducedAction] {
            let pad = 2 * Int(DesktopWindowFeedback.outerBleed)
            for x in stride(from: pad + 6, to: image.pixelsWide - pad - 6, by: 3) {
                for y in stride(from: pad + 6, to: image.pixelsHigh - pad - 6, by: 3) {
                    if x < pad + 30 && (y < pad + 30 || y > image.pixelsHigh - pad - 30) { continue }
                    if x > image.pixelsWide - pad - 30 && (y < pad + 30 || y > image.pixelsHigh - pad - 30) { continue }
                    precondition((image.colorAt(x: x, y: y)?.alphaComponent ?? 1) == 0, "The settled and reduced-motion states must not shade the content")
                }
            }
        }
        func data(_ image: NSBitmapImageRep) -> Data { image.representation(using: .png, properties: [:])! }
        precondition(data(settled) == data(held), "Held recognition edge must not animate")
        precondition(data(reducedAction) == data(reducedRest), "Reduced motion must suppress the pulse")
        precondition(data(settled) != data(action), "An observed action can still briefly accent its local edge")
        precondition(data(opening) != data(settled), "The one-time corner acknowledgment must settle")
        let pad = 2 * Int(DesktopWindowFeedback.outerBleed)
        let x = settled.pixelsWide - pad - 1
        let y = settled.pixelsHigh / 2
        precondition((action.colorAt(x: x, y: y)?.alphaComponent ?? 0) > (settled.colorAt(x: x, y: y)?.alphaComponent ?? 0))
        let edgeAlpha = (settled.colorAt(x: x, y: y)?.alphaComponent ?? 0)
        precondition(edgeAlpha > 0.07 && edgeAlpha < 0.55, "Held outline must be visible but quiet")

        if CommandLine.arguments.count > 1 {
            let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, image) in [("opening",opening),("crossing",crossing),("settled",settled),("action",action),("reduced",reducedRest)] {
                try data(image).write(to: folder.appendingPathComponent(name + ".png"))
            }
        }
        print("PASS recognition edge: visible low-opacity sweep, transparent content once settled, no redraw, local action, reduced motion, reversible exit")
    }
}
