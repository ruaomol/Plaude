import AppKit
import ImageIO
import WebKit
import PiKit
@testable import Plaude

/// Production WebKit documents, original CDS components and isolated snapshots.
/// Order a nonactivating panel so visibility and intersection are real.
@main struct PanelArtworkMotion {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await check(rail: false)
                try await check(rail: true)
                print("PASS: Chat artwork and Code native row icons play in WebKit, without shifting rows or replaying on token changes. Hidden and reduced panels stay still.")
                app.terminate(nil)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    @MainActor static func check(rail: Bool) async throws {
        let scene = rail ? "rail" : "activity"
        let host = CodePanelWebSurface.Coordinator(desktop: rail)
        let web = host.makeView()
        let window = NSPanel(contentRect: NSRect(x: 16, y: 70, width: 350, height: 680),
                             styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.contentView = web
        // A background runner's ordinary panel can be completely occluded.
        // Keep this nonactivating fixture visible without taking keyboard focus.
        window.level = .floating
        window.ignoresMouseEvents = true
        if let frame = NSScreen.main?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: frame.maxX - window.frame.width - 8, y: frame.maxY - 8))
        }
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            host.dispose()
            web.configuration.userContentController.removeScriptMessageHandler(forName: "workspace")
        }
        var errors = [String]()
        var snapshot: [String: Any] = [
            "scene": scene, "locale": "en", "sessionID": "test", "workspaceName": "Project",
            "workspacePath": "~/Project", "branch": "main", "git": true, "maximum": 80000, "used": 1500,
            "railPreferences": ["startsOpen": ["context": true]],
            "presented": false, "reducedMotion": false, "dark": false
        ]
        // The rail is controlled by AppStore. Echo its real preference reducer
        // into this isolated document without persisting preferences.
        var preferences = CodeRailPreferences(startsOpen: ["context": true])
        host.onAction = { [weak host] kind, value in
            if kind == "error" || kind == "loadError" { errors.append(value) }
            guard kind == "railPreference" else { return }
            guard let command = try? JSONDecoder().decode(JSON.self, from: Data(value.utf8)),
                  preferences.apply(command, session: "test") else {
                errors.append("Invalid rail preference action"); return
            }
            snapshot["railPreferences"] = preferences.projection
            host?.update(snapshot)
        }
        func wait(_ script: String, _ message: String) async throws {
            for _ in 0..<150 {
                if !errors.isEmpty { throw RPCError("WebKit: \(errors)") }
                if (try? await web.evaluateJavaScript(script)) as? Bool == true { return }
                try await Task.sleep(for: .milliseconds(24))
            }
            let details = try? await web.evaluateJavaScript("""
                JSON.stringify({visible:document.visibilityState, motion:matchMedia('(prefers-reduced-motion: reduce)').matches,
                  glyphs:[...document.querySelectorAll('[data-code-section],[data-panel-art]')].map(x=>[x.dataset,x.offsetWidth,!!x.closest('[inert]')]),
                  effects:document.getAnimations().map(a=>[a.id,a.playState])})
                """)
            throw RPCError("\(scene) \(message): \(String(describing:details))")
        }
        func save(_ name: String) async throws {
            let image = try await web.takeSnapshot(configuration: nil)
            guard let data = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else {
                throw RPCError("No panel image")
            }
            let root = URL(fileURLWithPath: ".build/panel-artwork-motion")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try png.write(to: root.appendingPathComponent(scene + "-" + name + ".png"))
        }
        func preview() async throws {
            // Scrub the production Web Animations timeline, not a recording of
            // the user's screen. Show the light canvas behind transparent WK.
            let url = URL(fileURLWithPath: "Artifacts/Plaude-" + scene + "-motion.gif")
            let frames = rail ? 6 : 31
            guard let gif = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frames, nil) else {
                throw RPCError("Cannot export panel preview")
            }
            CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(x: 0, y: 0, width: 350, height: 476)
            _ = try await web.evaluateJavaScript("window.steps=artEffects();steps.forEach(a=>a.pause());document.body.style.backgroundColor='var(--cds-surface-1)';void 0")
            for index in 0..<frames {
                _ = try await web.evaluateJavaScript("steps.forEach(a=>a.currentTime=\(index * 50))")
                let image = try await web.takeSnapshot(configuration: config)
                guard let frame = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw RPCError("Missing artwork frame") }
                CGImageDestinationAddImage(gif, frame, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: index == frames - 1 ? 1.2 : 0.05]] as CFDictionary)
            }
            _ = try await web.evaluateJavaScript("steps.forEach(a=>a.finish());document.body.style.backgroundColor='';window.steps=[];void 0")
            guard CGImageDestinationFinalize(gif) else { throw RPCError("Cannot finalize panel preview") }
        }
        host.update(snapshot)
        try await wait("!!document.querySelector('[inert] [data-code-section],[inert] [data-panel-art]')", "hidden document")
        _ = try await web.evaluateJavaScript("""
          window.artEffects=()=>document.getAnimations().filter(a=>a.id==='panel-art');
          window.artNames=()=>new Set(artEffects().map(a=>{
             const node=a.effect.target.closest('[data-panel-art]') || a.effect.target.closest('section')?.querySelector('[data-code-section]');
             return node?.dataset.panelArt||node?.dataset.codeSection;
          }));
          window.trigger=()=>[...document.querySelectorAll('[data-panel-art=context],[data-code-section=environment]')].find(x=>x.offsetWidth);
          window.folder=()=>document.querySelector('button[data-action=folder]');
          window.hover=()=>(folder()||trigger()).dispatchEvent(new PointerEvent('pointerover',{bubbles:true}));
          window.geometry=()=>[...document.querySelectorAll('[data-panel-art],[data-code-section]')].map(x=>{
             const b=(x.hasAttribute('data-code-section')?x.closest('section'):x).getBoundingClientRect();return [b.x,b.y,b.width,b.height].join(',')
          }).join(';');
          void 0
          """)
        let expected = rail ? "['environment','context']" : "['progress','artifacts','context']"
        for dark in [false, true] {
            snapshot["dark"] = dark
            snapshot["presented"] = true
            snapshot["reducedMotion"] = false
            host.update(snapshot)
            try await wait("\(expected).every(x=>artNames().has(x))", "missing illustration parts")
            if rail {
                try await wait("""
                    !document.querySelector('.rail-frames,.rail-sketch,[data-code-section] svg') &&
                    ['Computer','Folder','GitBranch','Capacity'].every(name=>
                      document.querySelector('[data-rail-glyph="'+name+'"] [data-cds=Icon][aria-hidden=true]')) &&
                    artEffects().length>=2 && artEffects().every(a=>
                      a.effect.target.matches('[data-rail-glyph] > [data-cds=Icon]') &&
                      a.effect.getTiming().duration<=220)
                    """, "expected native row glyphs, not title illustrations or panel movement")
            }
            let frozen = try await web.evaluateJavaScript("""
                (()=>{
                  const effects=artEffects();
                  window.layoutBefore=geometry();
                  for(const a of effects){a.pause();const t=a.effect.getTiming();a.currentTime=t.delay+t.duration*.35;}
                  return effects.filter(a=>getComputedStyle(a.effect.target).transform!=='none').length;
                })()
                """) as? Int ?? 0
            guard frozen >= (rail ? 2 : 3) else { throw RPCError("\(scene): no intermediate poses") }
            try await save(dark ? "dark" : "light")
            if !dark && CommandLine.arguments.contains("--preview") { try await preview() }
            _ = try await web.evaluateJavaScript("artEffects().forEach(a=>a.finish())")
            try await wait("artEffects().length===0 && geometry()===layoutBefore", "artwork shifted layout")
            try await save(dark ? "dark-settled" : "light-settled")
            if rail {
                snapshot["branch"] = dark ? "release" : "preview"
                snapshot["used"] = dark ? 12400 : 32800
                host.update(snapshot)
                try await wait("document.body.innerText.includes('"+(dark ? "release" : "preview")+"') && !artEffects().length",
                               "branch or token update replayed glyphs")
                _ = try await web.evaluateJavaScript("""
                   window.railSection=trigger().closest('section');
                   window.disclosure=railSection.querySelector('button[aria-expanded]');
                   window.viewport=railSection.closest('aside').firstElementChild;
                   window.oldScroll=viewport.scrollTop;
                   folder().focus({preventScroll:true});hover();void 0
                   """)
                try await wait("""
                    artEffects().length===1 && folder().contains(artEffects()[0].effect.target) &&
                    folder()===document.activeElement && viewport.scrollTop===oldScroll && geometry()===layoutBefore
                    """, "hover or focus disturbed the rail")
                _ = try await web.evaluateJavaScript("artEffects().forEach(a=>a.finish());disclosure.focus({preventScroll:true});void 0")
                snapshot["used"] = dark ? 12401 : 32801
                host.update(snapshot)
                try await Task.sleep(for: .milliseconds(75))
                try await wait("""
                    !artEffects().length && disclosure===document.activeElement &&
                    viewport.scrollTop===oldScroll && geometry()===layoutBefore
                    """, "token update disturbed the rail")
                _ = try await web.evaluateJavaScript("disclosure.click()")
                try await wait("disclosure.getAttribute('aria-expanded')==='false'", "collapse did not begin")
                try await Task.sleep(for: .milliseconds(50))
                _ = try await web.evaluateJavaScript("disclosure.click()")
                try await wait("""
                    disclosure.getAttribute('aria-expanded')==='true' &&
                    railSection.querySelector('[data-rail-panel]')?.offsetHeight>0 &&
                    !artEffects().length && geometry()===layoutBefore &&
                    disclosure===document.activeElement && viewport.scrollTop===oldScroll
                    """, "rapid reversal disturbed geometry, focus or scroll")
                _ = try await web.evaluateJavaScript("disclosure.blur()")
            } else {
                _ = try await web.evaluateJavaScript("hover()")
                try await wait("artNames().has('context')", "pointer replay missing")
            }
            snapshot["presented"] = false
            host.update(snapshot)
            try await wait("!!trigger().closest('[inert]') && !artEffects().length", "hidden panel kept playing")
            snapshot["presented"] = true
            snapshot["reducedMotion"] = true
            host.update(snapshot)
            try await wait("document.documentElement.dataset.reduceMotion==='true' && !trigger().closest('[inert]')", "reduced panel")
            _ = try await web.evaluateJavaScript("hover()")
            try await Task.sleep(for: .milliseconds(180))
            guard try await web.evaluateJavaScript("!artEffects().length") as? Bool == true else {
                throw RPCError("\(scene): motion despite reduced setting")
            }
        }
        guard !rail else { return }
        snapshot["scene"] = "files"
        snapshot["files"] = [
            ["absPath": "/fixture/notes.md", "relativePath": "notes.md", "name": "notes.md", "isDirectory": false],
            ["absPath": "/fixture/src", "relativePath": "src", "name": "src", "isDirectory": true]
        ]
        host.update(snapshot)
        try await wait("document.querySelectorAll('[data-tree-row]').length===2", "file tree")
        _ = try await web.evaluateJavaScript("""
            window.treeGlyph=i=>document.querySelectorAll('[data-tree-primary]')[i].firstElementChild;
            window.fileMotion=()=>getComputedStyle(treeGlyph(0)).transitionDuration;
            void 0
            """)
        try await wait("fileMotion()!=='0.24s'", "file glyph moved with reduced motion")
        snapshot["reducedMotion"] = false
        host.update(snapshot)
        try await wait("fileMotion()==='0.24s' && getComputedStyle(treeGlyph(1)).transitionDuration!=='0.24s'", "file motion changed the original directory caret")
    }
}
