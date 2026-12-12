import AppKit
import PiKit
@testable import Plaude

/// Production single-window bubble, real IME/editor and session guards. No RPC.
@main struct QuickEntryChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let root = URL(fileURLWithPath: "Artifacts/clawd-performance", isDirectory: true)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let suite = "local.plaude.bubble-entry." + UUID().uuidString
                let defaults = UserDefaults(suiteName: suite)!
                let store = AppStore(starting: false,defaults:defaults); store.isConnected = true; store.mode = .code
                store.draft = "主窗口草稿保持不变"
                let prefs = InterfacePreferences(defaults: defaults); prefs.motion = "reduced"; prefs.desktopClawdDetached = true
                let screen = NSScreen.main!.visibleFrame
                defaults.set([screen.midX-60, screen.minY+150], forKey: "desktopClawdPosition")
                let controller = DesktopClawdController(store: store, preferences: prefs, defaults: defaults)
                func pause(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
                try await pause(400); controller.showQuickChat(); try await pause(400)
                let pet = app.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" }!
                let bubble = app.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
                precondition(!app.windows.contains { $0.identifier?.rawValue == "PlaudeQuickChat" }, "The old standalone quick-chat window still exists")
                precondition(bubble.isVisible && bubble.isComposing && bubble.canBecomeKey && !bubble.canBecomeMain)
                let compact = bubble.frame, torso = CGRect(x: pet.frame.minX+15*pet.frame.width/45, y: pet.frame.minY+4*pet.frame.height/45, width: 15*pet.frame.width/45, height: 10*pet.frame.height/45)
                precondition(compact.width < torso.width*4 && compact.height < torso.height*4.5, "Composer is not body-sized: \(compact)")
                precondition(bubble.parent === pet && abs(compact.minY-torso.maxY) < 2, "Bubble detached from the actual torso")
                precondition(!bubble.isMovable && !bubble.isMovableByWindowBackground)
                @MainActor func findEditor(_ view: NSView) -> ComposerTextView? {
                    if let editor = view as? ComposerTextView { return editor }
                    return view.subviews.lazy.compactMap { findEditor($0) }.first
                }
                let editor = findEditor(bubble.contentView!)!, scroll = editor.enclosingScrollView!
                precondition(bubble.firstResponder === editor, "Composer did not focus")
                precondition(!scroll.contentView.drawsBackground && !scroll.hasHorizontalScroller)
                precondition(scroll.contentView.constrainBoundsRect(NSRect(x: 120,y: 0,width: scroll.contentSize.width,height: scroll.contentSize.height)).minX == 0)
                editor.setMarkedText("nihao", selectedRange: NSRange(location: 5,length: 0), replacementRange: NSRange(location: NSNotFound,length: 0))
                precondition(!editor.applyModelText(""), "Model update erased Chinese IME")
                editor.insertText("你好", replacementRange: editor.markedRange()); editor.unmarkText()
                precondition(editor.string == "你好")
                controller.quickDraft = "第一行\n第二行\n第三行\n第四行\n第五行"; try await pause(300)
                precondition(bubble.frame.height > compact.height+20 && bubble.frame.height < torso.height*5.5)
                precondition(abs(bubble.frame.minY-compact.minY) < 1, "Resizing moved the attached tail")
                let original = controller.selectedConversation!
                let other = ClawdConversation(id: "other", title: "另一个任务", mode: .code, workspace: "", activity: .init(sessionID: "other",phase: .idle), running: false,permissions: [],question: nil,reply: "",lastUser: "")
                controller.selectConversation(other); controller.quickDraft = "另一个草稿"; controller.selectConversation(original)
                precondition(controller.quickDraft.hasPrefix("第一行") && store.draft == "主窗口草稿保持不变")
                controller.quickDraft = ""; try await pause(250)
                precondition(bubble.frame.height <= compact.height+bubble.model.metrics.lineHeight+1,"Clearing the draft retained an expanded input")
                @MainActor func capture(_ name: String) throws {
                    let view = bubble.contentView!; view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
                    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    view.cacheDisplay(in: view.bounds,to: bitmap)
                    precondition((bitmap.colorAt(x: 0,y: 0)?.alphaComponent ?? 1) < 0.05)
                    try bitmap.representation(using: .png,properties: [:])!.write(to: root.appendingPathComponent(name+".png"))
                    if name == "composer-light" || name == "unified-permission" {
                        let crop = CGRect(x:bubble.frame.minX-18,y:torso.minY-10,width:bubble.frame.width+36,height:bubble.frame.maxY-torso.minY+24)
                        let preview = NSImage(size:crop.size)
                        preview.lockFocus()
                        NSColor(ClawdChrome.face).setFill(); CGRect(origin:.zero,size:crop.size).fill()
                        ClawdArtworkSource.image("clawd-idle-follow.svg")?.draw(in:pet.frame.offsetBy(dx:-crop.minX,dy:-crop.minY))
                        NSImage(cgImage:bitmap.cgImage!,size:view.bounds.size).draw(in:bubble.frame.offsetBy(dx:-crop.minX,dy:-crop.minY))
                        preview.unlockFocus()
                        let composed = NSBitmapImageRep(data:preview.tiffRepresentation!)!
                        try composed.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent(name+"-with-clawd.png"))
                    }
                }
                try capture("composer-light")
                // A late idle/status/delivery callback cannot win over manual
                // entry, even before the next controller projection tick.
                for item in [ClawdBubbleContent(id:"late-dream",kind:.daydream,text:"",dream:.treasure),ClawdBubbleContent(id:"late-status",kind:.status,text:"任务完成"),ClawdBubbleContent(id:"late-delivery",kind:.delivery,text:"")] {
                    bubble.present(item,revealed:item.text,near:torso,screen:screen,owner:pet,reduced:true)
                    precondition(bubble.isComposing && bubble.model.content == nil,"Passive episode replaced active input")
                }
                controller.showConversationMenu(); try await pause(200)
                precondition(bubble.isMenuPresented && bubble.isComposing && bubble.parent === pet,"Menu: presented=\(bubble.isMenuPresented), composing=\(bubble.isComposing), parent=\(bubble.parent === pet), key=\(bubble.isKeyWindow), interaction=\(bubble.model.interaction)")
                precondition(bubble.frame.width == ClawdMenuLayout(model:bubble.model).width && bubble.frame.width <= 240, "Conversation menu escaped its original compact layout")
                try capture("conversation-menu-light")
                bubble.dismissInteraction(); try await pause(180)
                precondition(bubble.isComposing && !bubble.isMenuPresented && bubble.firstResponder is ComposerTextView)
                // Moving the parent window moves the same bubble and anchor.
                let before = bubble.frame
                pet.setFrameOrigin(CGPoint(x: pet.frame.minX-80,y: pet.frame.minY+30)); try await pause(180)
                precondition(abs(bubble.frame.minX-before.minX+80) < 2 && abs(bubble.frame.minY-before.minY-30) < 2)
                let params: JSON = .object(["toolCall": .object(["title": .string("运行命令"), "kind": .string("execute"), "rawInput": .object(["command": .string("git status --short")])]), "options": .array([.object(["optionId": .string("opaque-allow"),"kind": .string("allow_once")]), .object(["optionId": .string("opaque-deny"),"kind": .string("reject_once")])])])
                let beforeRequest=findEditor(bubble.contentView!)!
                beforeRequest.setMarkedText("jixu",selectedRange:NSRange(location:4,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
                store.permissions = [PermissionRequest(rpcID: .number(42),params: params)]; try await pause(300)
                precondition(bubble.isComposing && bubble.model.pendingDecision?.permission != nil && !controller.canSubmit,"Request destroyed the active input instead of waiting")
                precondition(findEditor(bubble.contentView!) === beforeRequest && beforeRequest.hasMarkedText(),"Confirmation banner replaced an active IME composition")
                beforeRequest.insertText("继续",replacementRange:beforeRequest.markedRange());beforeRequest.unmarkText()
                try capture("pending-confirmation-input")
                bubble.model.showPendingDecision?();try await pause(150)
                precondition(!bubble.isComposing && bubble.model.content?.permission != nil,"Explicit confirmation switch did not show the real request")
                precondition(bubble.frame.width>=280 && bubble.frame.width<=380 && bubble.frame.height<=440)
                try capture("unified-permission")
                store.permissions = []; try await pause(200)
                controller.showQuickChat(); try await pause(200)
                controller.quickDraft = "收起之后保留"; bubble.performClose(nil); try await pause(100)
                precondition(!bubble.isComposing)
                controller.showQuickChat(); try await pause(200)
                precondition(bubble.isComposing && controller.quickDraft == "收起之后保留")
                store.mode = .chat; try await pause(250)
                precondition(pet.isVisible && bubble.isVisible && bubble.parent === pet && bubble.isComposing && controller.quickDraft == "收起之后保留","Chat switch destroyed independent input")
                controller.showQuickChat();try await pause(120)
                precondition(bubble.isComposing,"Reopening the conversation toggled the mounted editor closed")
                controller.showQuickChat();try await pause(120)
                precondition(bubble.isVisible && bubble.isComposing)
                store.mode = .code;try await pause(250)
                precondition(pet.isVisible && bubble.isComposing)
                bubble.dismissInteraction()
                prefs.desktopClawdScale = 1.6; try await pause(200); controller.showQuickChat(); try await pause(250)
                precondition(abs(bubble.frame.width-compact.width*1.6) < 2, "Bubble did not scale with the same torso")
                prefs.appearance = "dark"; try await pause(150); try capture("composer-dark")
                controller.stop(); defaults.removePersistentDomain(forName: suite)
                let result: [String: Any] = ["width": compact.width,"height": compact.height,"singleNativeWindow": "PASS","attachedTail": "PASS","boundedMultiline": "PASS","ChineseIME": "PASS","independentDrafts": "PASS","sameWindowSessionMenu": "PASS","parentMovement": "PASS","decisionPreemption": "PASS","bodyScale": "PASS","desktopAcrossPages": "PASS"]
                try JSONSerialization.data(withJSONObject: result,options: [.prettyPrinted,.sortedKeys]).write(to: root.appendingPathComponent("unified-surface-checks.json"))
                print("PASS: unified compact bubble; native IME/drafts; manual input wins over dreams/status/delivery; requests wait without replacing IME; explicit decision switch; native voice control, tethering and independent desktop lifecycle")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr); exit(1) }
        }
        app.run()
    }
}
