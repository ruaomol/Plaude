import AppKit
import HermesKit
import SwiftUI
import WebKit

@testable import Claudex

struct Spec {
  var name: String
  var camera: String
  var size: CGSize
  var pose: String?
  var face: URL?
  var reduced = false
  var expressive = true
}
@MainActor final class Model: ObservableObject {
  @Published var spec: Spec
  init(_ v: Spec) { spec = v }
}
@MainActor struct Scene: View {
  @ObservedObject var model: Model
  let assets: URL
  var body: some View {
    let s = model.spec
    OriginalClawdSVG(
      url: assets.appendingPathComponent(s.name), viewport: s.camera, reduceMotion: s.reduced,
      face: s.face,
      transitionDuration: 0.18, expressive: s.expressive, pose: s.pose
    )
    .frame(width: s.size.width, height: s.size.height)
  }
}
struct Failure: Error, CustomStringConvertible {
  var description: String
  init(_ text: String) { description = text }
}
@main struct Probe {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        try await run()
        exit(0)
      } catch {
        fputs("FAIL \(error)\n", stderr)
        exit(1)
      }
    }
    app.run()
  }
  @MainActor static func run() async throws {
    let args = CommandLine.arguments
    let fm = FileManager.default
    guard args.count == 4, ["capture", "verify", "framing"].contains(args[3]) else {
      throw Failure("Pass asset directory, frame directory and capture/verify")
    }
    let capturing = args[3] == "capture"
    let assets = URL(fileURLWithPath: args[1], isDirectory: true)
    let faces = ClawdAssets.directory
    let folder = URL(fileURLWithPath: args[2], isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let full = "-4 1 26 17"
    let top = "-3 3 22 15"
    let side = ClawdCallSideArtwork.presentation(
      character: .iroha, sharing: true, edge: .left, activity: .listening, motion: .watching
    ).viewport
    let sidePhone = ClawdCallSideArtwork.presentation(
      character: .iroha, sharing: false, edge: .left, activity: .listening, motion: .watching)
    let fullSize = CGSize(width: 156, height: 102)
    let topSize = CGSize(width: 76, height: 48)
    let sideSize = CGSize(width: 44, height: 44)
    var spec = Spec(name: "clawd-call-dialing.svg", camera: full, size: fullSize)
    let model = Model(spec)
    let host = NSHostingView(rootView: Scene(model: model, assets: assets))
    let window = NSPanel(
      contentRect: NSRect(origin: .zero, size: fullSize),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.contentView = host
    window.isReleasedWhenClosed = false
    window.backgroundColor = .clear
    window.isOpaque = false
    window.ignoresMouseEvents = true
    window.setFrameOrigin(NSPoint(x: 24, y: 80))
    window.orderFrontRegardless()
    func find<T: NSView>(_ v: NSView, _ kind: T.Type) -> [T] {
      (v as? T).map { [$0] } ?? v.subviews.flatMap { find($0, kind) }
    }
    func wait(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
    func load(_ spec: Spec) async throws -> (ClawdSVGSurface, WKWebView) {
      model.spec = spec
      window.setContentSize(spec.size)
      let key =
        assets.appendingPathComponent(spec.name).path + spec.camera
        + (spec.expressive ? ":expressive" : "") + (spec.reduced ? ":still" : "")
      let ready = spec.pose.map { "document.querySelector('body > svg')?.dataset.motion === '\($0)'" }
        ?? "!!document.querySelector('body > svg')"
      for _ in 0..<180 {
        host.layoutSubtreeIfNeeded()
        if let surface = find(host, ClawdSVGSurface.self).first, surface.loaded == key {
          let webs = find(surface, WKWebView.self)
          if webs.count == 1, let web = webs.first, !web.isLoading, web.alphaValue > 0.99,
            (try? await web.evaluateJavaScript(ready)) as? Bool == true
          {
            return (surface, web)
          }
        }
        try await wait(20)
      }
      throw Failure("Timeout loading \(key), \(find(host,ClawdSVGSurface.self).map(\.loaded))")
    }
    func setTime(_ web: WKWebView, _ seconds: Double) async throws {
      let js = """
        document.getAnimations().forEach(a=>{if (a instanceof CSSAnimation) {a.pause();a.currentTime=\(seconds*1000)}});
        document.querySelector('svg').pauseAnimations();document.querySelector('svg').setCurrentTime(\(seconds));
        void 0
        """
      _ = try await web.evaluateJavaScript(js)
    }
    func shot(_ web: WKWebView, _ name: String) async throws {
      let cfg = WKSnapshotConfiguration()
      cfg.snapshotWidth = NSNumber(value: Double(web.bounds.width) * 2)
      let img = try await web.takeSnapshot(configuration: cfg)
      guard
        let data = img.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0) })?.representation(
          using: .png, properties: [:])
      else { throw Failure("Empty snapshot \(name)") }
      try data.write(to: folder.appendingPathComponent(name + ".png"))
    }
    func check(_ test: Bool, _ reason: String) throws { if !test { throw Failure(reason) } }
    func matches(_ web: WKWebView, _ js: String) async throws -> Bool {
      try await web.evaluateJavaScript(js) as? Bool == true
    }
    var records: [[String: Any]] = []
    var poses: [[String: Any]] = []
    var faceNames: [String] = []
    var stillNames: [String] = []
    // Read the filenames selected by the application rather than duplicating the state map.
    let filenames = Set(
      ClawdCallActivityState.allCases.map(\.asset) + ClawdScreenMotion.allCases.map(\.asset)
        + ClawdMusicMotion.allCases.map(\.asset) + [
          ClawdCallSideArtwork.asset(edge: .left), ClawdCallSideArtwork.asset(edge: .right),
          sidePhone.url.lastPathComponent,
        ])
    let assetsList = filenames.sorted().map {
      String($0.dropFirst("clawd-".count).dropLast(".svg".count))
    }
    if args[3] == "framing" {
      for (camera, size, place) in [
        (top, topSize, "horizontal"), (sidePhone.viewport, sideSize, "vertical"),
      ] {
        for name in Set(ClawdCallActivityState.allCases.map(\.asset)).sorted() {
          let item = String(name.dropFirst("clawd-".count).dropLast(".svg".count))
          let vertical = place == "vertical"
          spec = Spec(
            name: vertical ? sidePhone.url.lastPathComponent : name, camera: camera, size: size,
            pose: vertical ? String(item.dropFirst("call-".count)) : nil)
          let (surface, web) = try await load(spec)
          for feeling in (item == "call-speaking" ? ["neutral", "surprised"] : ["neutral"]) {
            if feeling == "surprised" {
              surface.face = faces.appendingPathComponent("clawd-call-face-surprised.svg")
              surface.updateFace()
              // Seek the original host's Web Animation to its exact maximum
              // lift, then leave it there while sampling the speech/breath cycle.
              let holdPeak = """
                (() => {
                  const pose = window.clawdFace?.animations.find(a => a.effect.target.id === 'call-emotion-pose');
                  if (window.clawdFace?.name !== 'surprised' || !pose) return false;
                  pose.pause();
                  pose.currentTime = pose.effect.getTiming().duration * 0.32;
                  return getComputedStyle(pose.effect.target).transform !== 'none';
                })()
                """
              var lifted = false
              for _ in 0..<60 {
                if try await matches(web, holdPeak) {
                  lifted = true
                  break
                }
                try await wait(8)
              }
              try check(lifted, "Missing maximum surprised lift for " + place)
            }
            let times = [0.02, 0.2, 0.49, 0.78, 1.25, 1.65, 2.4, 3.85]
            for (index, t) in times.enumerated() {
              try await setTime(web, t)
              try await shot(web, "camera-\(place)-\(item)-\(feeling)-\(index)")
            }
          }
        }
      }
      return
    }
    let movieSet = [
      "call-listening", "call-speaking", "screen-guiding", "side-left", "side-right",
      "music-listening", "music-switching",
    ]
    for item in assetsList {
      let isSide = item.hasPrefix("side-")
      let isSidePhone = "clawd-" + item + ".svg" == sidePhone.url.lastPathComponent
      let isScreen = item.hasPrefix("screen-")
      let isMusic = item.hasPrefix("music-")
      spec = Spec(
        name: "clawd-" + item + ".svg", camera: isSidePhone ? sidePhone.viewport : isSide ? side : isScreen ? top : full,
        size: isSide ? sideSize : isScreen ? topSize : fullSize, pose: isSidePhone ? "listening" : isSide ? "watching" : nil,
        expressive: !isMusic)
      let (_, web) = try await load(spec)
      try await wait(50)
      let meta =
        try await web.evaluateJavaScript(
          """
          ({camera:document.querySelector('svg').getAttribute('viewBox'), animations:document.getAnimations().map(a=>a.animationName||'pose'), smil:document.querySelectorAll('animate,animateTransform,animateMotion').length})
          """) as! [String: Any]
      try check(meta["camera"] as? String == spec.camera, "Camera for \(item)")
      try check(
        !(meta["animations"] as? [String] ?? []).isEmpty || meta["smil"] as? Int ?? 0 > 0,
        "No activity motion in \(item)")
      if !isMusic {
        try check(
          try await matches(
            web,
            "!!document.querySelector('#eyes-js') && !!document.querySelector('#call-emotion-pose')"
          ), "Missing eye/pose anchors: \(item)")
      }
      records.append([
        "asset": item, "viewport": spec.camera,
        "slot": "\(Int(spec.size.width))×\(Int(spec.size.height))", "anims": meta,
      ])
      try await setTime(web, 0.86)
      try await shot(web, item)
      if capturing {
        let sampleCount = movieSet.contains(item) ? 40 : 8
        let stepSeconds = movieSet.contains(item) ? 0.12 : 0.65
        for i in 0..<sampleCount {
          if isSide && !isSidePhone {  // Scrub the real grip transition and its shoulder pivot together with each activity.
            let pose = ["watching", "speaking", "guiding", "listening", "focusing"][i / 8]
            if i % 8 == 0 {
              let from = ["focusing", "watching", "speaking", "guiding", "listening"][i / 8]
              _ = try await web.evaluateJavaScript(
                """
                document.getAnimations().filter(a=>a instanceof CSSTransition).forEach(a=>{a.finish()});
                document.querySelector('svg').dataset.motion='\(from)';getComputedStyle(document.querySelector('#side-grip')).transform;void 0
                """)
              _ = try await web.evaluateJavaScript(
                "document.querySelector('svg').dataset.motion='\(pose)';getComputedStyle(document.querySelector('#side-grip')).transform;void 0"
              )
            }
            _ = try await web.evaluateJavaScript(
              "document.getAnimations().filter(a=>a instanceof CSSTransition).forEach(a=>{a.pause();a.currentTime=Math.min(\((i%8)*120),a.effect.getTiming().duration)});void 0"
            )
          }
          try await setTime(web, Double(i) * stepSeconds + 0.02)
          try await shot(web, "frame-\(item)-\(i)")
        }
      }
      print("sampled \(item)")
      fflush(stdout)
    }
    if capturing { return }
    // Keep neutral body, breathing clock, and renderer on all nine contextual changes.
    spec = Spec(name: "clawd-call-listening.svg", camera: full, size: fullSize)
    let (faceRig, faceWeb) = try await load(spec)
    let faceLoads = faceRig.loadCount
    _ = try await faceWeb.evaluateJavaScript(
      "window.anchor=document.getElementById('body-js');window.baseAnim=document.getAnimations().find(a=>a instanceof CSSAnimation && a.animationName==='breathe');void 0"
    )
    for exp in CompanionExpression.allCases where exp != .neutral {
      let name = exp.rawValue
      let local = assets.appendingPathComponent(exp.asset!)
      let face =
        fm.fileExists(atPath: local.path) ? local : faces.appendingPathComponent(exp.asset!)
      faceRig.face = face
      faceRig.updateFace()
      try await wait(270)
      let valid = try await matches(
        faceWeb,
        "window.clawdFace?.name==='\(name)' && !!document.querySelector('#call-eye-gaze .face-peak') && !!document.querySelector('#call-eye-gaze .face-rest') && anchor===document.getElementById('body-js') && baseAnim && document.getAnimations().includes(baseAnim)"
      )
      try check(
        valid && faceRig.loadCount == faceLoads, "Expression reset the body or failed \(name)")
      faceNames.append(name)
    }
    try await wait(3300)
    try check(
      try await matches(
        faceWeb,
        "getComputedStyle(document.querySelector('#eyes-js .face-peak')).display==='none' && getComputedStyle(document.querySelector('#eyes-js .face-rest')).display!=='none'"
      ), "Expression did not settle")
    faceRig.face = nil
    faceRig.updateFace()
    try await wait(250)
    try check(
      try await matches(
        faceWeb,
        "window.clawdFace?.name==='neutral' && !!document.querySelector('#eyes-js .eyes-blink') && !document.querySelector('#eyes-js .face-peak')"
      ), "Neutral eyes did not return")
    for edge in ["left", "right"] {
      spec = Spec(
        name: "clawd-side-" + edge + ".svg", camera: side, size: sideSize, pose: "watching")
      let (surface, web) = try await load(spec)
      let loads = surface.loadCount
      _ = try await web.evaluateJavaScript(
        "window.root=document.querySelector('svg');window.grip=document.querySelector('#side-grip');window.breath=document.getAnimations().find(a=>a.animationName==='breathe');void 0"
      )
      for state in [
        "speaking", "guiding", "speaking", "opening", "listening", "focusing", "watching",
      ] {
        _ = try await web.evaluateJavaScript("getComputedStyle(grip).transform")
        surface.pose = state
        surface.updatePose()
        _ = try await web.evaluateJavaScript("getComputedStyle(grip).transform")
        // Sample the actual WebKit interpolation before reversing it. An
        // accessory window can be display-throttled, so explicitly seek the
        // native CSSTransition if its display clock has not started.
        try await wait(50)
        let diag =
          try await web.evaluateJavaScript(
            """
            (() => {
              const all = document.getAnimations();
              const t = all.find(a => a instanceof CSSTransition && a.effect.target === grip && a.transitionProperty === 'transform');
              if (!t) return {error: 'no grip transition'};
              const seek = !(t.effect.getComputedTiming().progress > 0);
              if (seek) {
                t.pause();
                t.currentTime = t.effect.getTiming().duration * 0.37;
              }
              const asMatrix = value => value === 'none' ? new DOMMatrix() : new DOMMatrix(value);
              const keys = t.effect.getKeyframes();
              const matrix = getComputedStyle(grip).transform;
              const value = asMatrix(matrix).b;
              const from = asMatrix(keys[0].transform).b;
              const to = asMatrix(keys[keys.length - 1].transform).b;
              return {
                same: root === document.querySelector('svg') && grip === document.getElementById('side-grip') && !!breath && all.includes(breath),
                motion: root.dataset.motion, progress: t.effect.getComputedTiming().progress,
                grip: matrix, source: seek ? 'timeline sample' : 'display clock',
                between: value > Math.min(from, to) && value < Math.max(from, to)
              };
            })()
            """) as! [String: Any]
        try check(
          diag["same"] as? Bool == true && diag["motion"] as? String == state
            && surface.loadCount == loads, "Rig replaced on \(edge)/\(state)")
        let p = diag["progress"] as? Double ?? -1
        try check(
          p > 0 && p < 1 && diag["between"] as? Bool == true,
          "Grip failed to interpolate on \(edge)/\(state): \(diag)")
        poses.append(["edge": edge, "state": state, "actual": diag])
      }
      spec.reduced = true
      spec.pose = "guiding"
      let (_, still) = try await load(spec)
      try await wait(90)
      try check(
        try await matches(
          still,
          "document.querySelector('svg').dataset.motion==='guiding' && document.getAnimations().every(a=>a.playState!=='running')"
        ), "Reduced side island moved")
      try await shot(still, "reduced-side-" + edge)
    }
    // Render NSImage from the same composition as StaticClawdSVG, for all call and shared-window states.
    for item in assetsList where !item.hasPrefix("side-") {
      let assetURL = assets.appendingPathComponent("clawd-" + item + ".svg")
      let face =
        item.hasPrefix("music-") ? nil : faces.appendingPathComponent("clawd-call-face-shy.svg")
      let xml = ClawdArtworkSource.withFace(
        try String(contentsOf: assetURL, encoding: .utf8), face: face)
      let clean = ClawdArtworkSource.withoutGroundPlane(xml)
      let url = try XMLDocument(xmlString: clean, options: [])
      url.rootElement()?.attribute(forName: "viewBox")?.stringValue =
        item.hasPrefix("screen-") ? top : full
      try check(
        NSImage(data: url.xmlData)?.tiffRepresentation != nil,
        "Reduced-motion image failed to decode \(item)")
      if face != nil {
        try check(
          (try url.nodes(forXPath: "//*[@class='face-rest']")).isEmpty,
          "Static face rest is overlaid \(item)")
      }
      stillNames.append(item)
    }
    for (name, camera, size, label) in [
      ("clawd-call-listening.svg", top, topSize, "normal-horizontal"),
      (sidePhone.url.lastPathComponent, sidePhone.viewport, sideSize, "normal-vertical"),
      ("clawd-call-listening.svg", full, fullSize, "normal-full"),
    ] {
      spec = Spec(name: name, camera: camera, size: size, pose: label == "normal-vertical" ? "listening" : nil)
      let (_, web) = try await load(spec)
      try await setTime(web, 0.85)
      try await shot(web, label)
    }
    // Interrupt a real replacement before its 180-ms retirement completes.
    // The old document stays attached while the incoming document loads.
    let (owner, original) = try await load(spec)
    spec.name = "clawd-call-receiving.svg"
    model.spec = spec
    var retained = false
    for _ in 0..<100 {
      if find(owner, WKWebView.self).count >= 2 && original.superview === owner {
        retained = true
        break
      }
      try await wait(3)
    }
    try check(retained, "Old renderer detached before replacement existed")
    try await wait(40)
    spec.name = "clawd-call-thinking.svg"
    model.spec = spec
    try await wait(25)
    spec.name = "clawd-call-speaking.svg"
    let (last, final) = try await load(spec)
    try await wait(220)
    let speakingWon = try await matches(
      final, "document.querySelector('svg').classList.contains('call-speaking')")
    try check(
      last === owner && original.superview == nil && find(owner, WKWebView.self).count == 1
        && speakingWon, "Stale renderer survived rapid state changes")
    let report: [String: Any] = [
      "crossfade": [
        "durationMs": 180, "outgoingHeldWhileIncomingLoads": retained,
        "soleFinalState": "call-speaking",
      ], "renderer": "macOS WKWebView / OriginalClawdSVG", "assets": records,
      "expressions": faceNames, "sideTransitions": poses, "staticDecoded": stillNames,
      "reducedSide": ["left", "right"], "result": "pass",
    ]
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      .write(to: folder.appendingPathComponent("verification.json"))
    print(
      "PASS \(assetsList.count) native animated documents, \(faceNames.count) expressions, \(poses.count) mid-flight pose transitions, \(stillNames.count) static images, both reduced-motion side rigs."
    )
  }
}
