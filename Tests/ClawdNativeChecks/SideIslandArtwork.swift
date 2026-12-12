import AppKit
import SwiftUI
import WebKit
import ImageIO
import UniformTypeIdentifiers
import PiKit
@testable import Plaude

private struct SideArtworkScene:View {
    var body:some View {
        VStack(spacing:8) {
            ForEach([ClawdCallIslandPlacement.Edge.left,.right],id:\.rawValue) { edge in
                HStack(spacing:8) {
                    ForEach(ClawdScreenMotion.allCases,id:\.rawValue) { state in
                        VStack(spacing:3) {
                            OriginalClawdSVG(url:ClawdAssets.directory.appendingPathComponent(ClawdCallSideArtwork.asset(edge:edge)),viewport:"-3 1 21 18",reduceMotion:false,pose:state.rawValue)
                                .frame(width:64,height:76)
                            Text(state.rawValue).font(.system(size:9)).foregroundStyle(.secondary)
                        }.frame(width:72,height:96)
                    }
                }
            }
        }.padding(12).background(Theme.canvas)
    }
}

@MainActor private final class SideArtworkMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onSpeechStart: (() -> Void)?
    var onEndpoint: (() -> Void)?
    var onUtterance: ((String) -> Void)?

    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}

@main struct SideIslandArtworkChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await verifyRolePortraits()
                if !CommandLine.arguments.contains("--roles-only") { try await run() }
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }

    @MainActor private static func verifyRolePortraits() async throws {
        for role in CompanionCallCharacter.allCases {
            try await verifyRolePortrait(role)
        }
        print("PASS: all three call skins retain one local SVG and its animation across activity changes on both vertical edges, with an integer Retina pixel scale in phone and sharing modes")
    }

    @MainActor private static func verifyRolePortrait(_ role: CompanionCallCharacter) async throws {
        let suite = "plaude.side-role." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let indexURL = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: indexURL)
        }
        let transport = ClawdSessionTransport(request: { method, _, _ in
            switch method {
            case "session/new": return .object(["sessionId": .string(suite)])
            case "_plaude/companion": return .object([:])
            case "session/prompt": return .object(["stopReason": .string("end_turn")])
            default: throw RPCError("Unexpected test request: " + method)
            }
        }, notify: { _, _ in }, bridge: { method, _, _ in method == "call_tasks" ? .array([]) : .null })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: indexURL, companionTransport: transport)
        store.isConnected = true
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.clawdSounds = false
        preferences.clawdCallTopics = false
        let microphone = SideArtworkMicrophone()
        let voice = VoiceInput(requestMicrophone: { true }, makeSession: { microphone })
        let call = ClawdCallController(store: store, preferences: preferences, voice: voice)
        let presentation = ClawdCallIslandPresentation()
        presentation.showIsland()
        presentation.setEdge(.left)
        let host = NSHostingView(rootView: ClawdCallSideIslandView(call: call, presentation: presentation))
        let window = NSPanel(contentRect: NSRect(x: 80, y: 180, width: 64, height: 80),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        window.orderFrontRegardless()
        defer { call.end(); store.shutdown(); window.close() }

        func find<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
            (view as? View).map { [$0] } ?? view.subviews.flatMap { find(type, in: $0) }
        }
        func wait(_ reason: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<200 {
                host.layoutSubtreeIfNeeded()
                if try await condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw RPCError("Timed out waiting for \(role.rawValue) \(reason)")
        }
        call.start(character: role)
        try await wait("idle call") { call.activity == .listening && call.session == suite && !call.busy }
        for edge in [ClawdCallIslandPlacement.Edge.left, .right] {
            presentation.setEdge(edge)
            for sharing in [false, true] {
                presentation.sharingChanged(sharing)
                let label = "\(role.rawValue) \(edge.rawValue) \(sharing ? "sharing" : "phone")"
                let selector = sharing ? "svg[data-side-edge]" : "svg[data-side-phone]"
                let breathName = sharing ? "breathe" : "compact-breathe"
                var ready: (ClawdSVGSurface, WKWebView)?
                try await wait(label + " live portrait") {
                    guard let surface = find(ClawdSVGSurface.self, in: host).first else { return false }
                    let asset = sharing ? ClawdCallSideArtwork.asset(edge: edge) : "clawd-side-phone.svg"
                    let art = role.artwork(asset)
                    let webs = find(WKWebView.self, in: surface)
                    guard surface.loaded.hasPrefix(art.path), webs.count == 1,
                          let web = webs.first, !web.isLoading, web.alphaValue > 0.99 else { return false }
                    if try await web.evaluateJavaScript("!!document.querySelector('body > svg')") as? Bool != true { return false }
                    ready = (surface, web)
                    return true
                }
                guard let (surface, web) = ready else { throw RPCError("No rendered portrait for " + label) }
                let loadCount = surface.loadCount
                _ = try await web.evaluateJavaScript("window.testSidePortrait=document.querySelector('body > svg');void 0")

                func checkPose(_ pose: String) async throws {
                    try await wait(label + " pose " + pose) {
                        guard find(ClawdSVGSurface.self, in: host).first === surface, surface.loadCount == loadCount,
                              find(WKWebView.self, in: surface).count == 1,
                              find(WKWebView.self, in: surface).first === web else {
                            throw RPCError(label + " reloaded a visible portrait while changing pose")
                        }
                        let projection = try await web.evaluateJavaScript("""
                            (() => {
                                const svg = document.querySelector('\(selector)');
                                const pose = svg?.getAttribute('data-motion') === '\(pose)';
                                const retained = svg === window.testSidePortrait;
                                if (matchMedia('(prefers-reduced-motion: reduce)').matches) return { pose, retained, continuous: true };
                                const breath = document.getAnimations().find(a => a.animationName === '\(breathName)');
                                if (!breath || !Number.isFinite(breath.currentTime)) return { pose: false, retained, continuous: !window.testSideBreath };
                                const continuous = !window.testSideBreath ||
                                    (window.testSideBreath === breath && breath.currentTime >= window.testSideBreathTime);
                                window.testSideBreath = breath;
                                window.testSideBreathTime = breath.currentTime;
                                return { pose, retained, continuous };
                            })()
                            """) as? [String: Bool]
                        guard projection?["retained"] == true, projection?["continuous"] == true else {
                            throw RPCError(label + " replaced SVG content or restarted its breathing animation")
                        }
                        return projection?["pose"] == true
                    }
                }

                try await checkPose(sharing ? "watching" : "listening")
                microphone.onSpeechStart?()
                try await wait(label + " speech started") { call.activity == .receiving }
                try await checkPose(sharing ? "listening" : "receiving")
                microphone.onEndpoint?()
                try await wait(label + " pending transcript") { call.activity == .transcribing }
                try await checkPose(sharing ? "focusing" : "transcribing")
                microphone.onUtterance?("")
                try await wait(label + " returned to idle") { call.activity == .listening && !call.busy }
                try await checkPose(sharing ? "watching" : "listening")

                let retinaGrid = try await web.evaluateJavaScript("""
                    (() => {
                        const matrix = document.querySelector('\(selector)').getScreenCTM();
                        return [matrix.a * 0.5, matrix.d * 0.5, matrix.e * 2, matrix.f * 2];
                    })()
                    """) as? [Double]
                guard let retinaGrid, retinaGrid.count == 4,
                      retinaGrid.prefix(2).allSatisfy({ abs($0 - 1) < 0.001 }),
                      retinaGrid.suffix(2).allSatisfy({ abs($0 - $0.rounded()) < 0.001 }) else {
                    throw RPCError(label + " costume grid did not align to Retina pixels: \(String(describing: retinaGrid))")
                }
            }
        }
    }

    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:"Artifacts/side-island-portrait-20261117")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        precondition(ClawdCallSideArtwork.state(activity:.receiving,speaking:false,background:false) == .listening)
        precondition(ClawdCallSideArtwork.state(activity:.thinking,speaking:false,background:false) == .focusing)
        precondition(ClawdCallSideArtwork.state(activity:.listening,speaking:true,background:false) == .speaking)
        precondition(ClawdCallSideArtwork.state(activity:.listening,speaking:false,background:true) == .guiding)
        precondition(ClawdCallSideArtwork.state(activity:.listening,speaking:false,background:false,opening:true) == .opening)
        let host=NSHostingView(rootView:SideArtworkScene())
        let window=NSWindow(contentRect:CGRect(x:100,y:150,width:496,height:224),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=host;window.orderFrontRegardless();defer { window.orderOut(nil) }
        func webs(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs) }
        var ready=false
        for _ in 0..<300 {
            let all=webs(host)
            if all.count == 12 {
                var count=0
                for web in all where (try? await web.evaluateJavaScript("!!document.querySelector('svg[data-side-edge]') && document.getAnimations().length>0")) as? Bool == true { count+=1 }
                if count == 12 { ready=true;break }
            }
            try await Task.sleep(for:.milliseconds(20))
        }
        guard ready else { throw RPCError("Vertical artwork did not load as twelve animated native SVG surfaces") }
        func rigs(_ view:NSView)->[ClawdSVGSurface] { (view as? ClawdSVGSurface).map{[$0]} ?? view.subviews.flatMap(rigs) }
        let surfaces=rigs(host)
        let loads=surfaces.map(\.loadCount)
        for web in webs(host) { _=try await web.evaluateJavaScript("window.sideRig=document.querySelector('svg[data-side-edge]');void 0") }
        var interpolating=false
        for state in ClawdScreenMotion.allCases {
            for surface in surfaces { surface.pose=state.rawValue;surface.updatePose() }
            try await Task.sleep(for:.milliseconds(65))
            for web in webs(host) {
                let moving=try await web.evaluateJavaScript("document.getAnimations().some(a=>a.transitionProperty==='transform'&&a.effect.target.id==='side-grip'&&a.playState==='running')")
                interpolating = interpolating || moving as? Bool == true
            }
        }
        precondition(surfaces.map(\.loadCount) == loads,"Changing pose reloaded the SVG and restarted its animation phase")
        precondition(interpolating,"Pose changes jumped instead of interpolating the actual grip transform")
        for web in webs(host) {
            let retained=try await web.evaluateJavaScript("window.sideRig===document.querySelector('svg[data-side-edge]')")
            precondition(retained as? Bool == true,"Pose transition replaced the live SVG document")
        }
        for (index,surface) in surfaces.enumerated() { surface.pose=ClawdScreenMotion.allCases[index % 6].rawValue;surface.updatePose() }
        try await Task.sleep(for:.milliseconds(500))
        for web in webs(host) {
            let valid=try await web.evaluateJavaScript("!!document.querySelector('#side-grip circle') && !!document.querySelector('#side-attention')")
            precondition(valid as? Bool == true)
        }
        let movie=CGImageDestinationCreateWithURL(folder.appendingPathComponent("side-artwork-motion.gif") as CFURL,UTType.gif.identifier as CFString,12,nil)!
        CGImageDestinationSetProperties(movie,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        for frame in 0..<12 {
            for web in webs(host) { _=try await web.evaluateJavaScript("document.getAnimations().forEach(a=>{a.pause();a.currentTime=\(frame*260+100)});void 0") }
            try await Task.sleep(for:.milliseconds(30))
            host.layoutSubtreeIfNeeded();host.displayIfNeeded()
            let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:bitmap)
            CGImageDestinationAddImage(movie,bitmap.cgImage!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.13]] as CFDictionary)
            if frame == 4 { try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("side-artwork-states.png")) }
        }
        precondition(CGImageDestinationFinalize(movie))
        print("PASS: two magnifier rigs, six pose targets in native WebKit, no reload across rapid pose reversals, original proportions and continuous CSS animation")
    }
}
