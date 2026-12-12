import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct ProviderApprovalRoutingProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await run()
                app.terminate(nil)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-approval-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("provider-probe")
        try fixture.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let screenshots = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let screenshots { try FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true) }

        for (provider, skipAntigravity, persistentOnly) in [
            (CodeProvider.codex, false, false), (.antigravity, false, false),
            (.antigravity, true, false), (.antigravity, true, true)
        ] {
            let suite = "plaude.approval-routing." + provider.rawValue + "." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(true, forKey: "independentRuntimeV1")
            let codex = CodexWorkspace(server: CodexAppServer(executable: executable, useExistingDaemon: false))
            let antigravity = AntigravityACPManager(executable: executable, geminiDirectory: folder.appendingPathComponent("gemini"))
            let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent(suite+".json"),
                                 codexWorkspace: codex, antigravityManager: antigravity)
            defer { store.shutdown() }
            store.mode = .code
            store.codeProvider = provider
            store.isConnected = true
            store.workspace = folder.path
            store.codexApprovalPolicy = "on-request"
            store.selectAntigravityPermissionPreset(.requestReview)
            store.draft = persistentOnly ? "Inspect the persistent fixture" : "Inspect the isolated fixture"

            let prefs = InterfacePreferences(defaults: defaults)
            prefs.desktopClawdEnabled = false
            let view = CodeWorkspaceView().environmentObject(store).environmentObject(prefs)
                .environment(\.plaudeReduceMotion, true)
            let bounds = NSRect(x: 0, y: 0, width: skipAntigravity ? 520 : 800, height: 720)
            let host = NSHostingView(rootView: view)
            host.frame = bounds
            let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFront(nil)
            defer { window.orderOut(nil) }
            let send = Task { await store.send() }
            defer { send.cancel() }

            let webPage = "decisions.html"
            let selector = provider == .codex ? "[data-codex-approval-surface]" : "[data-antigravity-approval]"
            let web: WKWebView = try await wait("rendered \(provider.rawValue) approval") {
                guard let web = webView(in: host, page: webPage),
                      (try? await web.evaluateJavaScript("!!document.querySelector('\(selector)')")) as? Bool == true else { return nil }
                return web
            }
            let receiptURL = folder.appendingPathComponent(provider.rawValue + "-decision.json")
            if FileManager.default.fileExists(atPath: receiptURL.path) {
                throw RPCError("Provider responded before the user's choice")
            }
            if provider == .antigravity {
                let _: Bool = try await wait("Antigravity pill buttons and wrapped options") {
                    let valid = try? await web.evaluateJavaScript("""
                    (() => {
                      const card=document.querySelector('[data-antigravity-approval]');
                      const pill=button=>{
                        const rect=button.getBoundingClientRect();
                        const style=getComputedStyle(button);
                        return Math.abs(rect.height-28)<=1 && parseFloat(style.borderTopLeftRadius)>=rect.height/2;
                      };
                      if(![...card.querySelectorAll('.ag-approval-actions button')].every(pill)
                          || getComputedStyle(card.querySelector('.ag-approval-icon'),'::after').width!=='4px') return false;
                      const label=card.querySelector('[data-option-id="grant-fixture-session"] .ag-approval-option-label');
                      const range=document.createRange();
                      range.selectNodeContents(label);
                      const bounds=label.getBoundingClientRect();
                      const lines=[...range.getClientRects()];
                      return new Set(lines.map(line=>line.top)).size>1 &&
                        lines.every(line=>line.left>=bounds.left-1 && line.right<=bounds.right+1) &&
                        card.scrollWidth<=card.clientWidth+1;
                    })()
                    """)
                    return valid as? Bool == true ? true : nil
                }
                let _: Bool = try await wait("Antigravity waiting terminal disclosure") {
                    guard let transcript = webView(in: host, page: "index.html") else { return nil }
                    let valid = try? await transcript.evaluateJavaScript("""
                    (() => {
                      const tool=document.querySelector('[data-ag-waiting][data-ag-step="terminal"]');
                      return !document.querySelector('[data-antigravity-approval]') &&
                        tool?.querySelector('button[aria-expanded="true"] code')?.textContent === 'pwd' &&
                        tool.querySelector('.ag-terminal-command code')?.textContent === 'pwd';
                    })()
                    """)
                    return valid as? Bool == true ? true : nil
                }
                store.draft = "Keep this draft"
                let _: NSTextView = try await wait("visible Antigravity composer beneath the permission card") {
                    guard let editor = editor(in: host, text: "Keep this draft"),
                          !editor.isHiddenOrHasHiddenAncestor,
                          editor.convert(editor.bounds, to: nil).midY < web.convert(web.bounds, to: nil).midY else { return nil }
                    return editor
                }
            }
            if let screenshots, !skipAntigravity {
                let image = try await web.takeSnapshot(configuration: nil)
                guard let tiff = image.tiffRepresentation,
                      let bitmap = NSBitmapImageRep(data: tiff),
                      let png = bitmap.representation(using: .png, properties: [:]) else {
                    throw RPCError("Could not capture the \(provider.rawValue) approval view")
                }
                try png.write(to: screenshots.appendingPathComponent("approval-\(provider.rawValue).png"))
            }

            let action: String
            if provider == .codex {
                action = """
                (() => {
                  const card = document.querySelector('[data-codex-approval-surface]');
                  const button = card.querySelector('button.is-primary:not([aria-haspopup])');
                  if (!button || !card.querySelector('pre')?.textContent.includes('pwd')) return false;
                  button.click();
                  return true;
                })()
                """
            } else if persistentOnly {
                action = """
                (() => {
                  const card=document.querySelector('[data-antigravity-approval]');
                  if (!card.querySelector('.ag-approval-submit')?.disabled ||
                      !card.querySelector('.ag-approval-skip[data-option-id=""]')) return false;
                  card.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
                  return true;
                })()
                """
            } else if skipAntigravity {
                action = """
                (() => {
                  const button=document.querySelector('.ag-approval-skip[data-option-id="deny-fixture"]');
                  if (!button || button.disabled) return false;
                  button.click();
                  return true;
                })()
                """
            } else {
                action = """
                (() => {
                  const card = document.querySelector('[data-antigravity-approval]');
                  if (!card.closest('.antigravity-permission-dock') || card.querySelectorAll('pre').length !== 1
                      || card.querySelector('pre').textContent !== 'pwd' || card.querySelector('.ag-approval-badge')
                      || card.querySelector('svg[data-ag-symbol="terminal"]')?.getAttribute('viewBox') !== '0 0 24 24') return false;
                  const scopes = [...card.querySelectorAll('button[role="radio"]')];
                  if (scopes.length !== 4 || scopes[0].getAttribute('aria-checked') !== 'true'
                      || scopes[1].dataset.optionId !== 'grant-fixture-session') return false;
                  scopes[0].dispatchEvent(new KeyboardEvent('keydown',{key:'2',bubbles:true,cancelable:true}));
                  return true;
                })()
                """
            }
            guard (try await web.evaluateJavaScript(action)) as? Bool == true else {
                throw RPCError("Could not use the native \(provider.rawValue) card")
            }
            if provider == .antigravity, !skipAntigravity {
                let _: Bool = try await wait("Antigravity scope selection") {
                    (try? await web.evaluateJavaScript("""
                    (() => {
                      const card=document.querySelector('[data-antigravity-approval]');
                      const button=card.querySelector('.ag-approval-submit[data-option-id="grant-fixture-session"]');
                      if(!button||button.disabled)return false;
                      card.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}));
                      return true;
                    })()
                    """)) as? Bool == true ? true : nil
                }
            }
            let receipt = try await wait("\(provider.rawValue) original JSON-RPC response") {
                guard let data = try? Data(contentsOf: receiptURL) else { return nil as JSON? }
                return try? JSONDecoder().decode(JSON.self, from: data)
            }
            if provider == .codex {
                guard receipt["id"] == .string("codex-approval-42"), receipt["result"]["decision"] == .string("accept") else {
                    throw RPCError("Wrong Codex approval acknowledgement")
                }
            } else {
                let expectedOption = skipAntigravity ? "deny-fixture" : "grant-fixture-session"
                let correctOutcome = persistentOnly
                    ? receipt["result"]["outcome"]["outcome"] == .string("cancelled")
                    : receipt["result"]["outcome"]["optionId"] == .string(expectedOption)
                guard receipt["id"] == .string("acp-approval-42"),
                      correctOutcome,
                      store.draft == "Keep this draft" else {
                    throw RPCError("Wrong Antigravity approval acknowledgement")
                }
            }
            let _: Bool = try await wait("\(provider.rawValue) card removed after receipt") {
                if webView(in: host, page: webPage) == nil { return true }
                return (try? await web.evaluateJavaScript("!document.querySelector('\(selector)')")) as? Bool == true ? true : nil
            }
            try FileManager.default.removeItem(at: receiptURL)
        }
        print("PASS: Provider composer approvals preserve native RPC IDs; Antigravity keeps its draft and submits the exact selected or skipped option")
    }

    @MainActor private static func editor(in view: NSView, text: String) -> NSTextView? {
        if let editor = view as? NSTextView, editor.string == text { return editor }
        for child in view.subviews {
            if let editor = editor(in: child, text: text) { return editor }
        }
        return nil
    }

    @MainActor private static func webView(in view: NSView, page: String) -> WKWebView? {
        if let web = view as? WKWebView, web.url?.lastPathComponent == page { return web }
        for child in view.subviews {
            if let web = webView(in: child, page: page) { return web }
        }
        return nil
    }

    @MainActor private static func wait<T>(_ label: String, _ value: () async throws -> T?) async throws -> T {
        let deadline = ContinuousClock.now + .seconds(12)
        while ContinuousClock.now < deadline {
            if let result = try await value() { return result }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw RPCError("Timed out waiting for " + label)
    }

    private static let fixture = #"""
    #!/usr/bin/env python3
    import json
    from pathlib import Path
    import sys

    ag = len(sys.argv) > 1 and sys.argv[1] == "acp"
    workspace = Path(__file__).parent
    thread = "019bcf8a-aed3-7431-a9e9-bd2fd47432a1"
    turn = "019bcf8a-aed3-7431-a9e9-bd2fd47432a2"
    acp_session = "antigravity-native-fixture"
    prompt_request = None

    def emit(message):
        print(json.dumps(dict(jsonrpc="2.0", **message)), flush=True)

    def reply(request, value):
        emit(dict(id=request["id"], result=value))

    def event(method, **params):
        emit(dict(method=method, params=params))

    for line in sys.stdin:
        request = json.loads(line)
        method = request.get("method")
        if method == "initialize":
            reply(request, {"protocolVersion": 1, "agentCapabilities": {}} if ag else {})
        elif method == "thread/start":
            reply(request, {"thread": dict(id=thread, cwd=str(workspace), status={"type": "idle"}, turns=[])})
        elif method == "turn/start":
            reply(request, {"turn": dict(id=turn, status="inProgress", items=[])})
            event("turn/started", threadId=thread, turn=dict(id=turn, status="inProgress", items=[]))
            event("item/started", threadId=thread, turnId=turn,
                  item=dict(type="commandExecution", id="command", command="pwd", status="inProgress"))
            emit(dict(id="codex-approval-42", method="item/commandExecution/requestApproval",
                      params=dict(threadId=thread, turnId=turn, itemId="command", command="pwd",
                                  cwd=str(workspace), availableDecisions=["accept", "acceptForSession", "decline", "cancel"])))
        elif method == "session/new":
            reply(request, dict(sessionId=acp_session, configOptions=[]))
        elif method == "session/prompt":
            prompt_request = request
            persistent_only = any(item.get("text") == "Inspect the persistent fixture" for item in request["params"]["prompt"])
            target = "/workspace/fixtures/approval-routing/isolated-command-approval-preview-with-a-deliberately-long-file-name.txt"
            allow_session = dict(optionId="grant-fixture-session", name=f"Yes, always allow this command in this conversation for '{target}'", kind="allow_always")
            allow_always = dict(optionId="grant-fixture-always", name=f"Yes, always allow this command for '{target}'", kind="allow_always")
            options = [allow_session, dict(optionId="deny-forever", name="Always deny", kind="reject_always")] if persistent_only else [
                dict(optionId="grant-fixture-once", name="Allow once", kind="allow_once"),
                allow_session, allow_always, dict(optionId="deny-fixture", name="Deny", kind="reject_once")]
            event("session/update", sessionId=acp_session,
                  update=dict(sessionUpdate="tool_call", toolCallId="command", title="Run pwd", kind="execute",
                              status="pending", rawInput={"command": "pwd"}))
            emit(dict(id="acp-approval-42", method="session/request_permission",
                      params=dict(sessionId=acp_session, toolCall=dict(toolCallId="command", kind="execute",
                                  title="Run pwd", rawInput={"command": "pwd"}),
                                  options=options)))
        elif method is None and request.get("id") in ("codex-approval-42", "acp-approval-42"):
            (workspace / (("antigravity" if ag else "codex") + "-decision.json")).write_text(json.dumps(request))
            if ag:
                reply(prompt_request, dict(stopReason="end_turn"))
            else:
                event("serverRequest/resolved", threadId=thread, requestId=request["id"])
                event("turn/completed", threadId=thread, turn=dict(id=turn,status="completed",items=[]))
        elif method and "id" in request:
            reply(request, {})
    """#
}
