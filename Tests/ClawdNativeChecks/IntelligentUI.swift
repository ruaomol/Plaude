import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct IntelligentUIChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { print("FAIL: Intelligent UI: \(error)"); exit(1) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let suite = "local.plaude.intelligent-ui." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!, directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let index = directory.appendingPathComponent("sessions.json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        let preferences = InterfacePreferences(defaults: defaults)
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/intelligent-ui.json"))) as! [String: Any]
        let rows = fixture["items"] as! [[String: String]], text = rows[1]["text"]!
        store.sessionID = "native-intelligent"; store.isConnected = true; store.draft = "保留草稿"
        store.transcript.items = rows.map { .init(id: $0["id"]!, kind: $0["kind"] == "user" ? .user : .assistant, text: $0["text"]!) }
        let host = NSHostingView(rootView: ChatTranscriptSurface().environmentObject(store).environmentObject(preferences))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 1000), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.orderOut(nil) }
        func webs(_ view: NSView) -> [WKWebView] { (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(webs) }
        var web: WKWebView?
        for _ in 0..<180 {
            web = webs(host).first
            if let web, (try? await web.evaluateJavaScript("!!document.querySelector('.intelligent-block')?.shadowRoot?.querySelector('.iui-card')")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let web else { throw RPCError("No native WKWebView") }
        func js(_ script: String) async throws -> Any? { try await web.evaluateJavaScript(script) }
        func require(_ expression: String, _ failure: String) async throws {
            guard try await js(expression) as? Bool == true else { throw RPCError(failure) }
        }
        try await require("!!document.querySelector('.intelligent-block')?.shadowRoot?.querySelector('.iui-card')", "Interactive component failed to mount: " + (store.error ?? "no native error"))
        _ = try await js("window.uiRoot=()=>document.querySelector('.intelligent-block').shadowRoot;window.uiClick=text=>[...uiRoot().querySelectorAll('button')].find(x=>x.textContent.trim()===text).click();window.uiResults=[];const original=window.plaudeIntelligentResult;window.plaudeIntelligentResult=r=>{uiResults.push(r);original(r);};void 0")
        try await require("!!uiRoot().querySelector('[data-cds-part=paint]') && !!document.querySelector('.assistant-turn>.reference-prose-host')", "Original button or surrounding prose lost")
        try await require("!uiRoot().querySelector('.claude-ui-error') && uiRoot().querySelectorAll('.iui-chart svg').length===1", "Program had parse errors or chart failed")
        _ = try await js("uiClick('增加预算');void 0")
        try await Task.sleep(for: .milliseconds(350))
        guard store.sessionRecords["native-intelligent"]?.intelligentUI?["ui-answer:0"]?.state["$budget"] == .number(350) else { throw RPCError("@Set did not reach the authoritative native store") }
        try await require("uiRoot().textContent.includes('230 元') && !uiRoot().querySelector('[role=alert]')", "Computed balance or native acknowledgement failed")
        _ = try await js("uiClick('带入对话');void 0")
        try await Task.sleep(for: .milliseconds(150))
        guard store.draft.hasPrefix("保留草稿"), store.draft.contains("请根据这个预算调整行程"), !store.isRunning else { throw RPCError("Composer action lost draft or submitted automatically") }
        let oldSurfaceID = try await js("document.querySelector('.intelligent-block').dataset.intelligentSurface") as! String
        web.reload()
        for _ in 0..<150 {
            if (try? await js("document.querySelector('.intelligent-block')?.dataset.intelligentSurface!==\(String(reflecting: oldSurfaceID)) && document.querySelector('.intelligent-block')?.shadowRoot?.textContent.includes('230 元')===true")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await require("document.querySelector('.intelligent-block')?.dataset.intelligentSurface!==\(String(reflecting: oldSurfaceID)) && document.querySelector('.intelligent-block')?.shadowRoot?.textContent.includes('230 元')===true", "WebKit reload lost native state or kept the old page identity")
        _ = try await js("window.uiRoot=()=>document.querySelector('.intelligent-block').shadowRoot;window.uiResults=[];window.uiPreviousResult=window.plaudeIntelligentResult;window.plaudeIntelligentResult=r=>{uiResults.push(r);window.uiPreviousResult(r);};void 0")
        let surfaceID = try await js("document.querySelector('.intelligent-block').dataset.intelligentSurface") as! String
        let block = IntelligentUI.blocks(in: text)[0]
        // Exercise the actual production message handler with an unsafe URL and
        // a stale source identity. Both must acknowledge failure, without mutation.
        let envelope: [String: Any] = ["action": "intelligentUI", "value": "ui-answer", "sessionID": "native-intelligent", "surfaceID": surfaceID, "blockIndex": 0, "programID": block.programID, "requestID": "unsafe-link", "operation": "link", "text": "javascript:alert(1)"]
        _ = try await web.callAsyncJavaScript("window.webkit.messageHandlers.chat.postMessage(message)", arguments: ["message": envelope], in: nil, contentWorld: .page)
        try await Task.sleep(for: .milliseconds(100))
        try await require("uiResults.some(x=>x.requestID==='unsafe-link'&&!x.success)", "Unsafe navigation was accepted")
        store.transcript.items[1].text = text.replacingOccurrences(of: "$budget = 300", with: "$budget = 400")
        try await Task.sleep(for: .milliseconds(100))
        var stale = envelope; stale["requestID"] = "stale-source"; stale["operation"] = "state"; stale["state"] = ["$budget": 999]
        _ = try await web.callAsyncJavaScript("window.webkit.messageHandlers.chat.postMessage(message)", arguments: ["message": stale], in: nil, contentWorld: .page)
        try await Task.sleep(for: .milliseconds(100))
        try await require("uiResults.some(x=>x.requestID==='stale-source'&&!x.success)", "Stale program wrote state")
        guard store.sessionRecords["native-intelligent"]?.intelligentUI?["ui-answer:0"]?.state["$budget"] == .number(350) else { throw RPCError("Rejected action changed state") }
        store.mode = .code
        try await Task.sleep(for: .milliseconds(250))
        try await require("!!uiRoot().querySelector('.code-prose-host') && document.documentElement.dataset.surface==='code'", "Code lost its own renderer")
        // Restart the owner from an isolated disk index; state does not depend
        // on browser localStorage or on retained React components.
        store.shutdown()
        let restored = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        guard restored.sessionRecords["native-intelligent"]?.intelligentUI?["ui-answer:0"]?.state["$budget"] == .number(350) else { throw RPCError("Native state did not survive reload") }
        restored.shutdown()
        print("PASS: production WebKit, source Claude button/prose/Code, local @Set and chart, native acknowledgement, preserved composer draft, no auto-send, unsafe URL and stale source rejection, disk-backed state recovery")
    }
}
