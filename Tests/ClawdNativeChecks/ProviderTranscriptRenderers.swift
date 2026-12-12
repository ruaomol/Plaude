import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Exercises the production Code workspace with isolated session and tool data.
@main struct ProviderTranscriptRenderersProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    private struct Renderer {
        let provider: CodeProvider
        let prompt: String
        let reply: String
        let thought: String
        let activity: String

        static let codex = Self(provider: .codex, prompt: ".codex-user-bubble", reply: ".codex-reply-prose", thought: "[data-codex-thought]", activity: "[data-codex-tools]")
        static let antigravity = Self(provider: .antigravity, prompt: ".ag-user-card", reply: ".ag-reply-prose", thought: "[data-ag-work]", activity: "[data-ag-tools]")
    }

    @MainActor private static func transcriptViews(_ view: NSView) -> [WKWebView] {
        if let web = view as? WKWebView { return web.url?.lastPathComponent == "index.html" ? [web] : [] }
        return view.subviews.flatMap { transcriptViews($0) }
    }

    @MainActor private static func wait(_ label: String, until check: () async throws -> Bool) async throws {
        for _ in 0..<160 {
            if (try? await check()) == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw RPCError("Timed out waiting for \(label)")
    }

    @MainActor private static func assertRenderer(_ renderer: Renderer, session: String, dark: Bool, in web: WKWebView) async throws {
        let provider = renderer.provider.rawValue
        try await wait("visible \(provider) session \(session)") {
            try await web.evaluateJavaScript("""
            (() => {
              const scene = document.querySelector('[data-session="\(session)"]');
              const turn = scene?.querySelector('[data-provider-turn="\(provider)"]');
              const root = document.documentElement.dataset;
              const prompt = turn?.querySelector('\(renderer.prompt)');
              const reply = [...(turn?.querySelectorAll('\(renderer.reply)')||[])].at(-1);
              return scene?.getBoundingClientRect().width > 0 && root.surface === 'code'
                && root.provider === '\(provider)' && root.mode === '\(dark ? "dark" : "light")'
                && prompt?.textContent.includes('Inspect \(session)')
                && reply?.querySelector('strong')?.textContent === 'Verified \(session)'
                && !!turn.querySelector('\(renderer.thought) button[aria-expanded]')
                && ('\(provider)' === 'antigravity' || !!turn.querySelector('\(renderer.activity) button[aria-expanded]'))
                && turn.getBoundingClientRect().right <= innerWidth + 1;
            })()
            """) as? Bool == true
        }
    }

    @MainActor private static func exerciseActivity(_ renderer: Renderer, session: String, in web: WKWebView) async throws -> String {
        let provider = renderer.provider.rawValue
        if renderer.provider == .antigravity { return try await exerciseAntigravity(session: session, in: web) }
        let setup = """
        const scene = document.querySelector('[data-session="\(session)"]');
        const turn = scene.querySelector('[data-provider-turn="\(provider)"]');
        const thought = turn.querySelector('\(renderer.thought)');
        const activity = turn.querySelector('\(renderer.activity)');
        """
        _ = try await web.evaluateJavaScript("""
        (() => {
          \(setup)
          thought.querySelector('button[aria-expanded="false"]')?.click();
          activity.querySelector('button[aria-expanded="false"]')?.click();
          return true;
        })()
        """)
        try await wait("\(provider) summary and tool list disclosure") {
            try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              return thought.querySelector('button[aria-expanded="true"]') !== null
                && thought.textContent.includes('Check the build')
                && activity.querySelector('button[aria-expanded="true"]') !== null
                && activity.textContent.includes('workspace-review')
                && activity.textContent.includes('swift build')
                && activity.textContent.includes('Renderer.swift');
            })()
            """) as? Bool == true
        }
        if renderer.provider == .codex {
            let glyphs = try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              return !!activity.querySelector('[data-codex-image-count="2"] svg[data-codex-icon="images"]')
                && ['read', 'edit', 'terminal', 'images'].every(kind =>
                Array.from(activity.querySelectorAll('svg[data-codex-icon="' + kind + '"]')).some(icon =>
                  icon.querySelector('path[d],rect,line,circle,polygon') && icon.getBoundingClientRect().width > 0));
            })()
            """) as? Bool == true
            guard glyphs else { throw RPCError("Codex tool activity did not use the original read, edit, terminal and image glyphs") }
        }
        // Each disclosure is a real focusable control. Opening both also checks
        // the adjacent step selection survives an independent disclosure.
        for step in ["swift build", "Renderer.swift"] {
            let didExpand = try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              const button = [...activity.querySelectorAll('button')].find(button =>
                button.textContent.includes('\(step)') && button.getAttribute('aria-expanded') === 'false');
              if (!button || button.disabled) return false;
              button.focus({preventScroll:true});
              if (document.activeElement !== button) return false;
              button.click();
              return true;
            })()
            """) as? Bool == true
            guard didExpand else { throw RPCError("\(provider) could not open the \(step) detail") }
        }
        try await wait("\(provider) command output and actual diff") {
            try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              return activity.querySelector('pre')?.textContent.includes('Build complete')
                && activity.textContent.includes('-oldRenderer()') && activity.textContent.includes('+newRenderer()');
            })()
            """) as? Bool == true
        }
        let presentation = try await web.evaluateJavaScript("""
        (() => {
          \(setup)
          const prompt = turn.querySelector('\(renderer.prompt)');
          const style = getComputedStyle(prompt);
          const promptBox = prompt.getBoundingClientRect();
          const turnBox = turn.getBoundingClientRect();
          if (!promptBox.width || !promptBox.height || !turnBox.width) return '';
          const rgba = style.backgroundColor;
          if (rgba === 'transparent' || rgba === 'rgba(0, 0, 0, 0)') return '';
          return JSON.stringify([rgba, style.borderRadius, style.borderInlineStartWidth,
            Math.round((promptBox.left - turnBox.left) / turnBox.width * 100)]);
        })()
        """) as? String ?? ""
        guard !presentation.isEmpty else { throw RPCError("\(provider) prompt did not have a visible styled bubble") }
        return presentation
    }

    @MainActor private static func exerciseAntigravity(session: String, in web: WKWebView) async throws -> String {
        let setup = """
        const scene=document.querySelector('[data-session="\(session)"]');
        const turn=scene.querySelector('[data-provider-turn="antigravity"]');
        const works=[...turn.querySelectorAll('[data-ag-work]')];
        """
        let didExpand = try await web.evaluateJavaScript("""
        (() => {
          \(setup)
          if (works.length!==2 || !works[0].textContent.includes('10')
              || !works[1].textContent.includes('27') || turn.querySelector('[data-ag-thought]')) return false;
          if (!works[0].nextElementSibling?.textContent.includes('The build is ready')) return false;
          works[0].querySelector('button[aria-expanded="false"]')?.click();
          return true;
        })()
        """) as? Bool == true
        guard didExpand else { throw RPCError("Antigravity did not group completed work around the progress message") }

        try await wait("Antigravity tool summary") {
            try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              const button=works[0].querySelector('[data-ag-tools] button[aria-expanded="false"]');
              if(!button||!button.querySelector('svg[data-ag-symbol="chevron_right"]')) return false;
              button.click();
              return true;
            })()
            """) as? Bool == true
        }
        try await wait("Antigravity file icons, line ranges, command description and overflow fade") {
            try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              const pane=works[0].querySelector('[data-ag-tools] .ag-disclosure-body');
              const icons=['swift','js','brackets-sky','svg'];
              return pane?.dataset.fade==='bottom' && pane.scrollHeight>pane.clientHeight
                && icons.every(name=>!!pane.querySelector('img[data-ag-file-icon="'+name+'"]'))
                && [...pane.querySelectorAll('.ag-file-range')].some(node=>node.textContent.includes('#L1-450'))
                && pane.textContent.includes('Check the renderer build');
            })()
            """) as? Bool == true
        }
        try await wait("Antigravity command disclosure") {
            try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              const button=[...works[0].querySelectorAll('[data-ag-step="terminal"] button[aria-expanded="false"]')]
                .find(node=>node.textContent.includes('Check the renderer build'));
              if(!button)return false;
              button.click();
              return true;
            })()
            """) as? Bool == true
        }
        try await wait("Antigravity original terminal details and turn changes") {
            try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              const terminal=works[0].querySelector('.ag-terminal-card');
              const review=turn.querySelector('[data-ag-changed-files]');
              if(!terminal?.textContent.includes('Build complete')||!terminal.querySelector('svg[data-ag-symbol="content_copy"]')
                  ||!review?.textContent.includes('+1')||!review.textContent.includes('-1'))return false;
              review.querySelector('[data-ag-review-changes]')?.click();
              return true;
            })()
            """) as? Bool == true
        }
        try await wait("Antigravity file diff and inline file references") {
            try await web.evaluateJavaScript("""
            (() => {
              \(setup)
              const diff=turn.querySelector('[data-ag-changed-files] pre');
              const link=turn.querySelector('.ag-reply-prose [data-ag-file]');
              return diff?.textContent.includes('+newRenderer()') && diff.textContent.includes('-oldRenderer()')
                && !!link?.querySelector('img[data-ag-file-icon="swift"]');
            })()
            """) as? Bool == true
        }
        _ = try await web.evaluateJavaScript("""
        (() => {
          \(setup)
          turn.querySelector('[data-ag-review-changes]').click();
          const button=works[0].querySelector('[data-ag-step="terminal"] button[aria-expanded="true"]');
          button?.click();
          return true;
        })()
        """)
        return try await web.evaluateJavaScript("""
        (() => {
          \(setup)
          const prompt=turn.querySelector('.ag-user-card');
          return getComputedStyle(prompt).backgroundColor;
        })()
        """) as? String ?? ""
    }

    @MainActor private static func capture(_ web: WKWebView, session: String, file: URL, bottom: Bool = false) async throws {
        _ = try await web.evaluateJavaScript("""
        (() => {
          const scene = document.querySelector('[data-session="\(session)"]');
          scene.dispatchEvent(new WheelEvent('wheel', {deltaY:-1,bubbles:true}));
          scene.scrollTop = \(bottom ? "scene.scrollHeight" : "0");
          return true;
        })()
        """)
        let image = try await web.takeSnapshot(configuration: nil)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            throw RPCError("Failed to encode \(file.lastPathComponent)")
        }
        try png.write(to: file)
    }

    private static func fixture(_ session: String) -> Transcript {
        let now = Date()
        var prompt = TranscriptItem(id: "user", kind: .user, text: "Inspect \(session)")
        prompt.timestamp = now.addingTimeInterval(-12)
        var thought = TranscriptItem(id: "thought", kind: .thought, text: "Check the build before reviewing the diff.")
        thought.timestamp = now.addingTimeInterval(-10)
        thought.thoughtEndedAt = now.addingTimeInterval(-6)
        let skill = TranscriptItem(id: "skill", kind: .tool, title: "skill_view", status: "completed",
            input: .object(["name": .string("workspace-review")]))
        let terminal = TranscriptItem(id: "terminal", kind: .tool, title: "terminal", status: "completed",
            input: .object(["command": .string("swift build")]),
            content: [.object(["type": .string("text"), "text": .string("Build complete")])])
        let diff = TranscriptItem(id: "edit", kind: .tool, title: "patch", status: "completed",
            input: .object(["path": .string("Sources/Renderer.swift")]),
            content: [.object(["type": .string("diff"), "oldText": .string("oldRenderer()"), "newText": .string("newRenderer()")])])
        let read = TranscriptItem(id: "read", kind: .tool, title: "read_file", status: "completed",
            input: .object(["path": .string("Web/ChatSurface/sidebar.jsx")]))
        let image = TranscriptItem(id: "view-image", kind: .tool, title: "view_image", status: "completed",
            input: .object(["path": .string("Artifacts/preview.png")]))
        let secondImage = TranscriptItem(id: "view-image-2", kind: .tool, title: "view_image", status: "completed",
            input: .object(["path": .string("Artifacts/diff.png")]))
        let reply = TranscriptItem(id: "reply", kind: .assistant, text: "**Verified \(session)**\n\n```swift\nnewRenderer()\n```")
        var transcript = Transcript()
        transcript.items = [prompt, thought, skill, diff, terminal, read, image, secondImage, reply]
        return transcript
    }

    private static func antigravityFixture(_ session: String, workspace: URL) -> Transcript {
        let base = Date().addingTimeInterval(-660)
        var transcript = Transcript()
        var user = TranscriptItem(id: "user", kind: .user, text: "Inspect \(session)")
        user.timestamp = base.addingTimeInterval(-1)
        transcript.items = [user]
        func update(_ seconds: Double, _ fields: [String: JSON]) {
            transcript.applyAntigravity(.object(fields), observedAt: base.addingTimeInterval(seconds))
        }
        update(0, ["sessionUpdate": .string("agent_thought_chunk"), "content": .object(["type": .string("text"), "text": .string("Check the build before reviewing the diff.")])])
        let paths = ["Renderer.swift", "loader.mjs", "activity.css", "preview.svg"]
        update(3, ["sessionUpdate": .string("tool_call"), "toolCallId": .string("read-0"), "kind": .string("read"),
            "title": .string("Read file"), "status": .string("completed"),
            "rawInput": .object(["AbsolutePath": .string(workspace.appendingPathComponent(paths[0]).path), "StartLine": .number(1), "EndLine": .number(450)])])
        update(6, ["sessionUpdate": .string("tool_call"), "toolCallId": .string("compile"), "kind": .string("execute"),
            "title": .string("Run command"), "status": .string("pending"),
            "rawInput": .object(["CommandLine": .string("swift build"), "Description": .string("Check the renderer build")])])
        update(10, ["sessionUpdate": .string("tool_call_update"), "toolCallId": .string("compile"), "status": .string("completed"),
            "rawOutput": .object(["combinedOutput": .string("Build complete"), "exitCode": .number(0)])])
        for index in 1...17 {
            let path = workspace.appendingPathComponent(paths[index % paths.count]).path
            update(Double(13 + index), ["sessionUpdate": .string("tool_call"), "toolCallId": .string("read-\(index)"), "kind": .string("read"),
                "title": .string("Read file"), "status": .string("completed"),
                "locations": .array([.object(["path": .string(path), "line": .number(Double(index))])])])
        }
        let edited = workspace.appendingPathComponent("Renderer.swift").path
        update(600, ["sessionUpdate": .string("tool_call"), "toolCallId": .string("change"), "kind": .string("edit"),
            "title": .string("Edit renderer"), "status": .string("completed"),
            "content": .array([.object(["type": .string("diff"), "path": .string(edited), "oldText": .string("oldRenderer()"), "newText": .string("newRenderer()")])])])
        update(602, ["sessionUpdate": .string("agent_message_chunk"), "content": .object(["type": .string("text"), "text": .string("The build is ready. I’ll verify the reply layout next.")])])
        update(610, ["sessionUpdate": .string("tool_call"), "toolCallId": .string("check"), "kind": .string("execute"),
            "title": .string("Check reply layout"), "status": .string("pending"),
            "rawInput": .object(["command": .string("git diff --check")])])
        update(637, ["sessionUpdate": .string("tool_call_update"), "toolCallId": .string("check"), "status": .string("completed")])
        update(639, ["sessionUpdate": .string("agent_message_chunk"), "content": .object(["type": .string("text"),
            "text": .string("**Verified \(session)**\n\n- Review [Renderer.swift](Renderer.swift) and run `swift build`.")])])
        return transcript
    }

    @MainActor static func run() async throws {
        let suite = "plaude.provider-renderers." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
        defaults.set(true, forKey: "independentRuntimeV1")
        defaults.set("normal", forKey: "codeTranscriptMode")
        for name in ["Renderer.swift", "loader.mjs", "activity.css", "preview.svg"] {
            try "fixture".write(to: temp.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let index = temp.appendingPathComponent("index.json")
        let piID = "provider-probe-pi"
        let oldCodexID = "provider-probe-legacy-codex"
        try JSONEncoder().encode([
            piID: SessionMetadata(mode: .code, cwd: temp.path, title: "Pi fixture"),
            oldCodexID: SessionMetadata(mode: .code, cwd: temp.path, title: "Codex fixture", codeProvider: .codex)
        ]).write(to: index)

        var snapshots: URL?
        if let flag = CommandLine.arguments.firstIndex(of: "--snapshot-dir"), flag + 1 < CommandLine.arguments.count {
            let url = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            snapshots = url
        }
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false

        for dark in [false, true] {
            let color = dark ? "dark" : "light"
            let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
            store.workspace = temp.path
            store.mode = .code
            store.isConnected = true
            store.sessionID = piID
            store.sessionTitle = "Pi fixture"
            store.transcript = fixture(piID)
            let view = CodeWorkspaceView()
                .environmentObject(store)
                .environmentObject(prefs)
                .defaultAppStorage(defaults)
                .environment(\.plaudeReduceMotion, true)
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: view)
            let frame = NSRect(x: 0, y: 0, width: 920, height: 820)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil); store.shutdown() }
            try await wait("production Code transcript") { transcriptViews(host).count == 1 }
            let web = transcriptViews(host)[0]
            try await wait("Pi Code transcript") {
                try await web.evaluateJavaScript("document.documentElement.dataset.provider === 'pi' && !!document.querySelector('[data-session=\(piID)] .code-turn .user-bubble')") as? Bool == true
            }

            // Park a real store-owned transcript. Provider fixtures model the
            // state after the backend has returned normal history rows.
            store.newConversation(.code)
            store.codeProvider = .codex
            let codexID = "codex:provider-probe"
            store.sessionID = codexID
            store.transcript = fixture(codexID)
            try await assertRenderer(.codex, session: codexID, dark: dark, in: web)
            let codexStyle = try await exerciseActivity(.codex, session: codexID, in: web)
            if let snapshots { try await capture(web, session: codexID, file: snapshots.appendingPathComponent("renderer-codex-\(color).png")) }

            let antigravityID = "antigravity:provider-probe"
            store.sessionID = antigravityID
            store.transcript = antigravityFixture(antigravityID, workspace: temp)
            try await assertRenderer(.antigravity, session: antigravityID, dark: dark, in: web)
            store.codeProvider = .antigravity
            let antigravityStyle = try await exerciseActivity(.antigravity, session: antigravityID, in: web)
            guard codexStyle != antigravityStyle else { throw RPCError("Provider prompt bubbles share the same \(color) presentation") }
            if let snapshots {
                try await capture(web, session: antigravityID, file: snapshots.appendingPathComponent("renderer-antigravity-\(color).png"))
                try await capture(web, session: antigravityID, file: snapshots.appendingPathComponent("renderer-antigravity-review-\(color).png"), bottom: true)
            }
            _ = try await web.evaluateJavaScript("document.querySelector('.ag-prose-file button[data-ag-file]').click()")
            try await wait("Antigravity inline file preview") { store.previewFile?.name == "Renderer.swift" }
            store.previewFile = nil

            store.sessionID = oldCodexID
            store.transcript = fixture(oldCodexID)
            try await assertRenderer(.codex, session: oldCodexID, dark: dark, in: web)
            guard transcriptViews(host).first === web else { throw RPCError("Changing session replaced its production WebKit view") }

            store.sessionID = antigravityID
            store.transcript = antigravityFixture(antigravityID, workspace: temp)
            await store.openCodeSplit(piID)
            guard store.codePaneSessionIDs == [antigravityID, piID] else { throw RPCError("Parked Pi session did not enter a Code split") }
            try await wait("a passive Pi split alongside Antigravity") {
                let panes = transcriptViews(host)
                guard panes.count == 2 else { return false }
                var pi = false, antigravity = false
                for pane in panes {
                    let owner = try await pane.evaluateJavaScript("""
                    (() => {
                      const doc = document.documentElement.dataset;
                      if (doc.pane !== 'split') return '';
                      if (doc.provider === 'pi' && document.querySelector('[data-session="\(piID)"] .code-turn .user-bubble') && !document.querySelector('[data-provider-turn]')) return 'pi';
                      if (doc.provider === 'antigravity' && document.querySelector('[data-session="\(antigravityID)"] .ag-user-card')) return 'antigravity';
                      return '';
                    })()
                    """) as? String
                    pi = pi || owner == "pi"
                    antigravity = antigravity || owner == "antigravity"
                }
                return pi && antigravity
            }
        }
        print("PASS: light and dark Code workspace, retained WKWebView provider switching, summary and tool disclosures, and independent split renderers")
    }
}
