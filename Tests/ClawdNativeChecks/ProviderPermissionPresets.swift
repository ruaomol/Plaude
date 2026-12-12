import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct ProviderPermissionPresetsProbe {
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

    @MainActor private static func run() async throws {
        let io = FileManager.default
        let folder = io.temporaryDirectory.appendingPathComponent("plaude-preset-" + UUID().uuidString)
        let autoProject = folder.appendingPathComponent("auto-project")
        let limitedProject = folder.appendingPathComponent("limited-project")
        let gemini = folder.appendingPathComponent("gemini")
        let appDirectory = gemini.appendingPathComponent("fixture-antigravity")
        for directory in [autoProject, limitedProject, appDirectory] {
            try io.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        defer { try? io.removeItem(at: folder) }
        let environment = ProcessInfo.processInfo.environment["PLAUDE_ANTIGRAVITY_APP_DATA_DIR"]
        setenv("PLAUDE_ANTIGRAVITY_APP_DATA_DIR", appDirectory.lastPathComponent, 1)
        defer {
            if let environment { setenv("PLAUDE_ANTIGRAVITY_APP_DATA_DIR", environment, 1) }
            else { unsetenv("PLAUDE_ANTIGRAVITY_APP_DATA_DIR") }
        }
        let baseSettings = Data(#"{"toolPermission":"request-review","enableTerminalSandbox":false,"includeDefaultCustomizations":false}"#.utf8)
        let baseURL = appDirectory.appendingPathComponent("settings.json")
        try baseSettings.write(to: baseURL)
        let executable = folder.appendingPathComponent("fixture-provider")
        try fixture.write(to: executable, atomically: true, encoding: .utf8)
        try io.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let suite = "plaude.provider-presets." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "independentRuntimeV1")
        let antigravity = AntigravityACPManager(executable: executable, geminiDirectory: gemini)
        let codex = CodexWorkspace(server: CodexAppServer(executable: executable, useExistingDaemon: false))
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("sessions.json"),
                             codexWorkspace: codex, antigravityManager: antigravity)
        defer { store.shutdown() }
        store.setInterfaceLocale("en-US")
        store.mode = .code
        store.codeProvider = .pi
        store.isConnected = true
        store.workspace = autoProject.path
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.desktopClawdEnabled = false
        let screenshots = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") }).map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let screenshots { try io.createDirectory(at: screenshots, withIntermediateDirectories: true) }
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(preferences)
            .defaultAppStorage(defaults).preferredColorScheme(.dark))
        let frame = NSRect(x: 0, y: 0, width: 1120, height: 740)
        host.frame = frame
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        try await checkPiTrigger(in: host, window: window, store: store)
        if CommandLine.arguments.contains("--pi-only") { return }

        let agTriggerSelector = "[data-testid=permissions-selector-trigger]"
        let agPopupSelector = "[data-testid=permissions-project-options]"
        let autoChoice = "[data-testid=permissions-preset-option-auto]"
        store.selectCodeProvider(.antigravity)
        try await waitFor("provider advertised Antigravity Auto") { store.antigravityAutoPermissionAvailable == true && !store.antigravityCatalogLoading }
        let agTrigger = try await findWeb(in: host, selector: agTriggerSelector)
        try await click(agTriggerSelector, in: agTrigger)
        try await waitFor("first Antigravity native menu request") { store.referenceMenu?.kind == "approval" }
        let agPopup = try await findWeb(in: host, selector: agPopupSelector, context: "first Antigravity popup")
        try await waitFor("the four original Antigravity permission options") {
            try await js("""
                (()=>{
                  const group=document.querySelector('[data-testid=permissions-project-options]');
                  const items=[...group.querySelectorAll('[role=menuitemradio]')];
                  const labels=['Request Review','Default','Auto','Turbo'];
                  const icons=['visibility','lock','shield','gpp_maybe'];
                  return items.length===4 && group.getAttribute('aria-label')==='Project-specific permissions' && items.every((row,i)=>
                    row.querySelector('.ag-permissions-label span')?.textContent===labels[i] &&
                    row.querySelector('.ag-permissions-description')?.textContent.length>0 &&
                    row.querySelector('[data-ag-symbol]')?.dataset.agSymbol===icons[i] &&
                    row.getAttribute('aria-checked')===String(i===1)) &&
                    items[1].querySelector('[data-testid=permissions-default-tag]')?.textContent==='Default' &&
                    !items[2].disabled && items[2].getAttribute('aria-disabled')!=='true';
                })()
                """, in: agPopup)
        }
        if let screenshots { try await captureMenu(in: agPopup, to: screenshots.appendingPathComponent("antigravity-permission-presets.png")) }
        try await click(autoChoice, in: agPopup)
        try await waitFor("saved Auto preset selected in the composer") {
            guard store.referenceMenu == nil, store.antigravityPermissionPreset == .auto else { return false }
            return try await js("document.querySelector('[data-testid=permissions-selector-trigger] span')?.textContent==='Auto'", in: agTrigger)
        }

        store.draft = "Test Antigravity preset routing"
        await store.send()
        let receipt = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: folder.appendingPathComponent("antigravity-prompt.json")))
        let config = receipt["settings"]
        try require(receipt["mode"] == .string("auto") && receipt["scopedDirectory"].string.hasPrefix("plaude-acp-") &&
                    config["toolPermission"] == .string("proceed-in-sandbox") && config["enableTerminalSandbox"] == .bool(true) &&
                    config["allowNonWorkspaceAccess"] == .bool(false) && config["includeDefaultCustomizations"] == .bool(false),
                    "Auto choice did not reach the matching native ACP profile and session mode")
        try require(try Data(contentsOf: baseURL) == baseSettings, "The preset changed shared Antigravity settings")

        let conversationTrigger = try await findWeb(in: host, selector: agTriggerSelector, excluding: agTrigger)
        try await click(agTriggerSelector, in: conversationTrigger)
        _ = try await findWeb(in: host, selector: agPopupSelector, context: "Antigravity popup after finishing the prompt")
        guard let oldMenu = store.referenceMenu?.id.uuidString else { throw RPCError("Missing permission menu request ID") }
        // Change the project before delivering a queued choice from the old popup.
        store.workspace = limitedProject.path
        _ = try await agPopup.callAsyncJavaScript("""
            window.webkit.messageHandlers.sidebar.postMessage({action:'approval',value:'turbo',provider:'antigravity',menuID});
            """, arguments: ["menuID": oldMenu], in: nil, contentWorld: .page)
        try await waitFor("obsolete permission popup dismissed") { store.referenceMenu == nil }
        try require(store.antigravityPermissionPreset == .standard, "An old project's popup changed the new project's permissions")

        store.selectCodeProvider(.pi)
        store.selectCodeProvider(.antigravity)
        try await waitFor("second project's ACP omits the Auto mode") {
            store.antigravityAutoPermissionAvailable == false && !store.antigravityCatalogLoading
        }
        let limitedTrigger = try await findWeb(in: host, selector: agTriggerSelector)
        try await click(agTriggerSelector, in: limitedTrigger)
        let limitedPopup = try await findWeb(in: host, selector: agPopupSelector, context: "second project's Antigravity popup")
        try await waitFor("Auto is shown disabled when absent from native mode options") {
            try await js("""
                (()=>{const option=document.querySelector('[data-testid=permissions-preset-option-auto]');
                  return !!option && (option.disabled || option.getAttribute('aria-disabled')==='true') &&
                    option.getAttribute('aria-checked')==='false';})()
                """, in: limitedPopup)
        }
        try await click("[data-testid=permissions-preset-option-request_review]", in: limitedPopup)
        try await waitFor("second project's Request Review choice") { store.referenceMenu == nil && store.antigravityPermissionPreset == .requestReview }
        store.useWorkspace(autoProject.path)
        try require(store.antigravityPermissionPreset == .auto, "Changing project did not recover its independent preset")

        store.codexApprovalPolicy = "on-request"
        store.selectCodeProvider(.codex)
        try await waitFor("Codex provider selected") { store.codexMode }
        let codexTrigger = try await findWeb(in: host, selector: "[data-codex-permissions-trigger]")
        try await click("[data-codex-permissions-trigger]", in: codexTrigger)
        let codexPopup = try await findWeb(in: host, selector: ".codex-permissions-popup")
        try await waitFor("actual Codex menu with three native choices") {
            try await js("""
                (()=>{
                  const menu=document.querySelector('.codex-permissions-popup');
                  const options=[...menu.querySelectorAll('[data-codex-permission-preset]')];
                  const ids=['request','guardian','full-access'];
                  const nativeIDs=['on-request','guardian-approvals','never'];
                  const labels=['Ask for approval','Approve for me','Full access'];
                  const dark=document.documentElement.dataset.mode==='dark';
                  const warning=dark?'rgb(255, 133, 73)':'rgb(226, 85, 7)';
                  return options.length===3 && options[0].querySelector('[data-codex-permission-icon=check]') &&
                    getComputedStyle(options[2]).color===warning &&
                    options.every((row,i)=>row.dataset.codexPermissionPreset===ids[i] && row.dataset.codexPermissionId===nativeIDs[i] &&
                    row.getAttribute('role')==='menuitemradio' && row.getAttribute('aria-checked')===String(i===0) &&
                    row.textContent.includes(labels[i]) && !!row.querySelector(`[data-codex-permission-icon="${ids[i]}"]`));
                })()
                """, in: codexPopup)
        }
        try await click("[data-codex-permission-preset=guardian]", in: codexPopup)
        try await waitFor("Codex auto reviewer selected in native state") {
            store.referenceMenu == nil && store.codexApprovalPreset == "guardian-approvals" && store.codexApprovalsReviewer == .guardianSubagent
        }
        let refreshedCodexTrigger = try await findWeb(in: host, selector: "[data-codex-permissions-trigger]")
        try await click("[data-codex-permissions-trigger]", in: refreshedCodexTrigger)
        let selectedMenu = try await findWeb(in: host, selector: ".codex-permissions-popup")
        try await waitFor("Codex guardian selection reopens as a checked radio") {
            try await js("document.querySelector('[data-codex-permission-preset=guardian]')?.getAttribute('aria-checked')==='true'", in: selectedMenu)
        }
        if let screenshots { try await captureMenu(in: selectedMenu, to: screenshots.appendingPathComponent("codex-permission-presets-dark.png")) }
        try await click("[data-codex-permission-preset=guardian]", in: selectedMenu)
        try await waitFor("Codex permission menu closed") { store.referenceMenu == nil }
        store.draft = "Test Codex guardian reviewer"
        await store.send()
        for request in ["thread-start", "turn-start"] {
            let requestURL = folder.appendingPathComponent("codex-\(request).json")
            let fields = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: requestURL))
            try require(fields["approvalsReviewer"] == .string("guardian_subagent") && fields["approvalPolicy"] == .string("on-request"),
                        "The guardian decision did not reach Codex \(request)")
        }
        try Data().write(to: folder.appendingPathComponent("finish-codex-turn"), options: .atomic)
        try await waitFor("Codex fixture turn settled") { !store.isRunning && !store.isSubmitting }
        for label in ["Cancel", "Confirm"] {
            let trigger = try await findWeb(in: host, selector: "[data-codex-permissions-trigger]")
            try await click("[data-codex-permissions-trigger]", in: trigger)
            let popup = try await findWeb(in: host, selector: ".codex-permissions-popup")
            try await click("[data-codex-permission-preset=full-access]", in: popup)
            try await waitFor("Full access requires a separate confirmation") { store.confirmation != nil }
            try require(store.codexApprovalPreset == "guardian-approvals", "Full access changed before confirmation")
            let dialog = try await findWeb(in: host, selector: "[role=alertdialog]", page: "decisions.html")
            let clicked = try await dialog.callAsyncJavaScript("""
                const button=[...document.querySelectorAll('[role=alertdialog] button')].find(node=>node.textContent.trim()===label);
                if(!button)return false; button.click(); return true;
                """, arguments: ["label": label], in: nil, contentWorld: .page)
            try require(clicked as? Bool == true, "Could not click \(label) in the actual confirmation dialog")
            try await waitFor("Full access confirmation \(label)") {
                store.confirmation == nil && store.codexApprovalPreset == (label == "Cancel" ? "guardian-approvals" : "never")
            }
        }
        await antigravity.close()
        print("PASS: Code approval popups use provider-specific modes, scoped settings, native capability gating, and the Codex guardian reviewer")
    }

    @MainActor private static func checkPiTrigger(in host: NSView, window: NSWindow, store: AppStore) async throws {
        let originalSize = window.frame.size
        defer {
            store.approval = nil
            store.isConnected = true
            store.setInterfaceLocale("en-US")
            window.setContentSize(originalSize)
        }
        store.setInterfaceLocale("zh-CN")
        let selector = "button[aria-haspopup=menu]:has([data-sidebar-glyph=Trust])"
        let trigger = try await findWeb(in: host, selector: selector)

        func checkBounds(_ label: String) async throws {
            var geometry: [String: Any] = [:]
            do {
                try await waitFor("complete Pi permission trigger for \(label)") {
                    geometry = try await trigger.callAsyncJavaScript("""
                        const button = document.querySelector(selector);
                        if (!button) return {};
                        const rect = button.getBoundingClientRect();
                        const caretElement = button.querySelector('[data-sidebar-glyph=CaretDown]');
                        const caret = caretElement.getBoundingClientRect();
                        const text = caretElement.previousElementSibling.textContent;
                        const hitsCaret = button.contains(document.elementFromPoint(
                            caret.x + caret.width / 2, caret.y + caret.height / 2));
                        const fits = text === label && rect.right <= innerWidth && rect.bottom <= innerHeight &&
                            caret.right <= rect.right && hitsCaret;
                        return {fits, text, right: rect.right, caretRight: caret.right, width: innerWidth,
                            bottom: rect.bottom, height: innerHeight, hitsCaret};
                        """, arguments: ["selector": selector, "label": label], in: nil, contentWorld: .page) as? [String: Any] ?? [:]
                    return geometry["fits"] as? Bool == true
                }
            } catch {
                throw RPCError("\(error), geometry: \(geometry)")
            }
        }
        try await checkBounds("自动")
        window.setContentSize(NSSize(width: 760, height: 540))
        host.layoutSubtreeIfNeeded()
        store.setInterfaceLocale("en-US")
        try await checkBounds("Auto")
        store.draft = "Keep this draft"
        store.codeUseWorktree = true
        for index in [2, 1, 4, 3, 1] {
            let current = try await findWeb(in: host, selector: "button[aria-haspopup=menu]:has([data-sidebar-glyph=Trust]), button[aria-haspopup=menu]:has([data-sidebar-glyph=Checklist])")
            try await click("button[aria-haspopup=menu]", in: current)
            let menu = try await findWeb(in: host, selector: "[role=menu]")
            try await waitFor("Pi radio buttons") { try await js("document.querySelectorAll('[role=menuitemradio]').length === 4", in: menu) }
            _ = try await menu.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]')[\(index - 1)].click(); void 0")
            try await waitFor("Pi choice landed without creating a session") {
                store.referenceMenu == nil && !store.busy && store.sessionID == nil && store.codeUseWorktree &&
                store.draft == "Keep this draft" && (index == 3 ? store.planning : !store.planning &&
                    store.approval?.mode == (index == 4 ? .off : index == 2 ? .manual : .smart))
            }
        }
        store.draft = ""; store.codeUseWorktree = false
        store.approval = ApprovalState(mode: .off)
        try await checkBounds("Bypass permissions")
        store.approval = nil
        store.isConnected = false
        try await checkBounds("Permission mode")

        try await click(selector, in: trigger)
        let popup = try await findWeb(in: host, selector: "[role=menu]")
        try await waitFor("Pi approval popup fits above its trigger") {
            try await js("""
                (() => {
                    const menu = document.querySelector('[role=menu]').getBoundingClientRect();
                    const anchor = document.querySelector('button[aria-haspopup=menu]').getBoundingClientRect();
                    return menu.top >= 0 && menu.left >= 0 && menu.right <= innerWidth &&
                        menu.bottom <= anchor.top && document.querySelectorAll('[role=menuitemradio]').length === 4;
                })()
                """, in: popup)
        }
        _ = try await popup.evaluateJavaScript("""
            document.activeElement.dispatchEvent(new KeyboardEvent('keydown', {key:'Escape', code:'Escape', bubbles:true})); void 0
            """)
        try await waitFor("Pi approval popup closed with Escape") {
            store.referenceMenu == nil && store.nativeMenuDepth == 0
        }
        print("PASS: Pi permission label, caret and upward menu fit the native Code composer in Chinese and English at regular and minimum window widths")
    }

    @MainActor private static func findWeb(in host: NSView, selector: String, page: String = "sidebar.html", context: String? = nil,
                                          excluding previous: WKWebView? = nil) async throws -> WKWebView {
        func descendants(_ view: NSView) -> [WKWebView] {
            (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(descendants)
        }
        do {
            return try await wait(context ?? selector) {
                for view in descendants(host) where view.url?.lastPathComponent == page && view !== previous {
                    let found = try? await view.callAsyncJavaScript("return !!document.querySelector(selector);", arguments: ["selector": selector], in: nil, contentWorld: .page)
                    if found as? Bool == true { return view }
                }
                return nil
            }
        } catch {
            var summaries: [String] = []
            for view in descendants(host) where view.url?.lastPathComponent == page {
                if let summary = try? await view.evaluateJavaScript("JSON.stringify({menu:!!document.querySelector('[role=menu]'),text:document.body.innerText.trim().slice(0,140)})") as? String {
                    summaries.append(summary)
                }
            }
            throw RPCError("\(error), WebKit views: \(summaries)")
        }
    }

    @MainActor private static func click(_ selector: String, in web: WKWebView) async throws {
        try await waitFor("enabled control \(selector)") {
            let clicked = try await web.callAsyncJavaScript("""
                const item=document.querySelector(selector);
                if(!item||item.disabled||item.getAttribute('aria-disabled')==='true')return false;
                item.click(); return true;
                """, arguments: ["selector": selector], in: nil, contentWorld: .page)
            return clicked as? Bool == true
        }
    }

    @MainActor private static func js(_ source: String, in web: WKWebView) async throws -> Bool {
        (try await web.evaluateJavaScript(source)) as? Bool == true
    }

    @MainActor private static func captureMenu(in web: WKWebView, to file: URL) async throws {
        let result = try await web.evaluateJavaScript("""
            (()=>{const box=document.querySelector('[role=menu]').getBoundingClientRect();
                return [box.x,box.y,box.width,box.height];})()
            """)
        guard let bounds = result as? [Double], bounds.count == 4 else { throw RPCError("Missing WebKit menu bounds") }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = NSRect(x: bounds[0], y: bounds[1], width: bounds[2], height: bounds[3])
            .insetBy(dx: -16, dy: -16).intersection(web.bounds)
        let image = try await web.takeSnapshot(configuration: configuration)
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { throw RPCError("Could not capture the provider menu") }
        try png.write(to: file)
    }

    private static func require(_ valid: Bool, _ message: String) throws {
        guard valid else { throw RPCError(message) }
    }

    @MainActor private static func waitFor(_ label: String, _ predicate: () async throws -> Bool) async throws {
        let _: Bool = try await wait(label) { try await predicate() ? true : nil }
    }

    @MainActor private static func wait<T>(_ label: String, _ value: () async throws -> T?) async throws -> T {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(12)
        while clock.now < deadline {
            if let result = try? await value() { return result }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw RPCError("Timed out waiting for \(label)")
    }

    private static let fixture = #"""
    #!/usr/bin/env python3
    import json
    from pathlib import Path
    import sys
    from threading import Thread
    from time import monotonic, sleep

    root = Path(__file__).resolve().parent
    cwd = Path.cwd()
    ag = "acp" in sys.argv
    mode = "default"
    thread = "019bcf8a-aed3-7431-a9e9-bd2fd47432b1"
    turn = "019bcf8a-aed3-7431-a9e9-bd2fd47432b2"

    def arg(name):
        return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else ""

    def options():
        available = ["default", "accept-edits", "plan"]
        if cwd.name == "auto-project":
            available.insert(2, "auto")
        return [dict(id="mode", category="mode", type="select", currentValue=mode,
                     options=[dict(value=value, name=value) for value in available])]

    def emit(value):
        print(json.dumps(dict(jsonrpc="2.0", **value)), flush=True)

    def reply(request, value):
        emit(dict(id=request["id"], result=value))

    def record(name, value):
        (root / name).write_text(json.dumps(value))

    def finish_turn():
        deadline = monotonic() + 15
        while not (root / "finish-codex-turn").exists():
            if monotonic() >= deadline:
                return
            sleep(0.02)
        emit(dict(method="turn/completed", params=dict(threadId=thread, turn=dict(id=turn, status="completed", items=[]))))

    for line in sys.stdin:
        request = json.loads(line)
        if "id" not in request:
            continue
        method = request.get("method")
        params = request.get("params", {})
        if method == "initialize":
            reply(request, dict(protocolVersion=1, agentCapabilities={}) if ag else {})
        elif method == "session/new":
            reply(request, dict(sessionId="permission-fixture-" + cwd.name, configOptions=options()))
        elif method == "session/list":
            reply(request, dict(sessions=[]))
        elif method == "session/set_config_option":
            if params.get("configId") == "mode":
                mode = params["value"]
            reply(request, dict(configOptions=options()))
        elif method == "session/prompt":
            dirname = arg("--cli_dir_name")
            settings = Path(arg("--gemini-dir")) / arg("--app-data-dir") / dirname / "settings.json"
            result = dict(mode=mode, scopedDirectory=dirname, settings=json.loads(settings.read_text()))
            record("antigravity-prompt.json", result)
            reply(request, dict(stopReason="end_turn"))
        elif method in ("model/list", "thread/list"):
            reply(request, dict(data=[]))
        elif method == "thread/start":
            record("codex-thread-start.json", params)
            reply(request, dict(thread=dict(id=thread, cwd=params.get("cwd", str(root)), status=dict(type="idle"), turns=[])))
        elif method == "turn/start":
            record("codex-turn-start.json", params)
            reply(request, dict(turn=dict(id=turn, status="inProgress", items=[])))
            Thread(target=finish_turn, daemon=True).start()
        else:
            reply(request, {})
    """#
}
