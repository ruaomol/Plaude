import AppKit
import PiKit
@testable import Plaude

@main struct ClawdStoreAndDockChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let startupSuite="local.plaude.cold-start."+UUID().uuidString
            let startupDefaults=UserDefaults(suiteName:startupSuite)!
            startupDefaults.set(true,forKey:"independentRuntimeV1")
            startupDefaults.set("Code",forKey:"workspaceMode")
            startupDefaults.set("previous-code-session",forKey:"lastSession.default")
            startupDefaults.set(true,forKey:"desktopClawdDetached")
            let cold=AppStore(defaults:startupDefaults)
            precondition(cold.mode == .chat && cold.sessionID == nil && cold.showsConversationHome && !cold.clawdAllowed,"Cold launch restored Code")
            cold.mode = .code
            precondition(!cold.clawdAllowed,"Pet allowed behind startup loading cover")
            let coldPreferences=InterfacePreferences(defaults:startupDefaults)
            let coldController=DesktopClawdController(store:cold,preferences:coldPreferences,defaults:startupDefaults)
            try! await Task.sleep(for:.milliseconds(180))
            precondition(!app.windows.contains { $0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.isVisible },"Detached position flashed a pet during launch")
            coldController.stop()
            let ready=AppStore(starting:false,defaults:startupDefaults)
            precondition(ready.mode == .chat && ready.sessionID == nil && ready.showsConversationHome && !ready.clawdAllowed)
            precondition(startupDefaults.string(forKey:"lastSession.default") == "previous-code-session","Launch deleted session history")
            let restored=DesktopClawdController(store:ready,preferences:coldPreferences,defaults:startupDefaults)
            try! await Task.sleep(for:.milliseconds(180))
            precondition(app.windows.contains { $0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.isVisible && $0.parent == nil },"Ready Chat failed to restore independent desktop pet")
            restored.stop()
            startupDefaults.removePersistentDomain(forName:startupSuite)
            let storeSuite="local.plaude.store-projection."+UUID().uuidString
            let storeDefaults=UserDefaults(suiteName:storeSuite)!
            defer { storeDefaults.removePersistentDomain(forName:storeSuite) }
            let store = AppStore(starting:false,defaults:storeDefaults)
            store.isConnected = true; store.mode = .code; store.sessionID = "native-fixture-code"
            store.draft = "主输入框的草稿"
            store.transcript.user("fixture")
            store.transcript.items.append(.init(id: "delegates", kind: .tool, title: "delegate_task", status: "in_progress", input: .object(["tasks": .array([.object([:]), .object([:])])])))
            store.isRunning = true
            store.newConversation(.chat)
            let parked = store.companionConversations().first { $0.id == "native-fixture-code" }!
            precondition(parked.mode == .code && parked.running && parked.activity.subagents == 2 && parked.activity.phase == .juggling)
            let params: JSON = .object(["sessionId": .string("native-fixture-code"), "toolCall": .object(["title": .string("Fixture permission")]), "options": .array([.object(["optionId": .string("opaque-fixture-17"), "kind": .string("allow_once"), "name": .string("Allow once")])])])
            store.client.onPermission?(.number(8001), params)
            let pending = store.companionConversations().first { $0.id == "native-fixture-code" }!
            precondition(pending.permissions.count == 1 && pending.activity.phase == .notification && store.permissions.isEmpty)
            store.resolveFromCompanion(session: "__draft__", requestID: pending.permissions[0].id, optionID: "opaque-fixture-17")
            store.resolveFromCompanion(session: pending.id, requestID: pending.permissions[0].id, optionID: "invented-option")
            precondition(store.companionConversations().first { $0.id == pending.id }!.permissions.count == 1)
            store.draft = "保留的主草稿"
            do { try await store.submitFromCompanion("quick fixture", session: "missing-session", expectedMode: .chat); preconditionFailure("Missing target accepted") }
            catch { precondition(store.draft == "保留的主草稿") }
            store.lastCompletedAt = .now; store.lastStopReason = "cancelled"
            precondition(store.companionConversations().first!.activity.phase != .attention)

            let fullReply=String(repeating:"连续完整回复",count:2500)
            store.transcript.items.append(.init(id:"long-answer",kind:.assistant,text:fullReply))
            precondition(store.companionConversations().first!.reply == fullReply,"Desktop projection truncated a long answer")

            let deliveryStore=AppStore(starting:false,defaults:storeDefaults)
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent("plaude-store-delivery-"+UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            defer { try? FileManager.default.removeItem(at:folder) }
            let artifactURL=folder.appendingPathComponent("answer.txt")
            try! "Delivered".write(to:artifactURL,atomically:true,encoding:.utf8)
            deliveryStore.workspace=folder.path;deliveryStore.mode = .code;deliveryStore.sessionID="delivered"
            deliveryStore.transcript.user("Make a file")
            deliveryStore.transcript.items.append(.init(id:"delivery",kind:.assistant,text:"[Answer]("+artifactURL.path+")"))
            deliveryStore.lastStopReason="end_turn"
            precondition(deliveryStore.companionConversations().first!.deliverables.map(\.url) == [artifactURL])
            deliveryStore.isRunning=true
            precondition(deliveryStore.companionConversations().first!.deliverables.isEmpty,"In-progress output was delivered")
            deliveryStore.isRunning=false;deliveryStore.lastStopReason="cancelled"
            precondition(deliveryStore.companionConversations().first!.deliverables.isEmpty,"Cancelled output was delivered")
            try! FileManager.default.removeItem(at:artifactURL);deliveryStore.lastStopReason="end_turn"
            precondition(deliveryStore.companionConversations().first!.deliverables.isEmpty,"A nonexistent output was delivered")

            let suite = "local.plaude.clawd-checks." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            let preferences = InterfacePreferences(defaults: defaults)
            let pointer=CGPoint(x:NSScreen.main!.visibleFrame.midX,y:NSScreen.main!.visibleFrame.midY)
            store.mode = .code
            let anchor = NSView(frame: CGRect(x: 0, y: 0, width: 96, height: 76))
            let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 300, height: 220), styleMask: [.titled,.closable,.miniaturizable], backing: .buffered, defer: false)
            window.title = "Clawd isolated dock regression"; window.contentView = anchor; window.orderFrontRegardless()
            let controller = DesktopClawdController(store: store, preferences: preferences,pointerLocation:{pointer})
            preferences.clawdDockAnchorChanged?(anchor, .carrying, true, false, nil)
            let panel = app.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.parent === window }!
            let pet = panel.contentView as! ClawdDesktopHitView
            let artwork = pet.artwork
            let originalSize = panel.frame.size
            precondition(panel.parent === window && !preferences.desktopClawdDetached)
            try! await Task.sleep(for:.milliseconds(180))
            precondition(!app.windows.contains { $0.identifier?.rawValue == "PlaudeClawdBubble" && $0.isVisible },"Docked main-window actor showed a desktop bubble")
            panel.orderOut(nil)
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            precondition(panel.isVisible, "A temporarily missing anchor left the docked companion invisible")
            store.mode = .chat
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            precondition(!panel.isVisible && panel.parent == nil, "A stale Code anchor leaked the pet into Chat")
            store.mode = .code; store.page = .projects
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            precondition(!panel.isVisible, "Pet leaked into project library")
            for page: SidebarPage in [.sessions, .artifacts, .scheduled, .customize] {
                store.page = page
                preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
                precondition(!panel.isVisible && panel.parent == nil, "Pet leaked into \(page)")
            }
            store.page = .conversation; store.showSettings = true
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            precondition(!panel.isVisible, "Pet leaked into Settings")
            store.showSettings = false
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            precondition(panel.isVisible && panel.parent === window)
            for key in [\AppStore.showSearch, \AppStore.showInspector, \AppStore.showCodeChanges, \AppStore.showCodeTerminal, \AppStore.showModelCLI] {
                store[keyPath: key] = true
                preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
                precondition(!panel.isVisible && panel.parent == nil, "A Code overlay retained the pet window")
                store[keyPath: key] = false
            }
            preferences.desktopClawdEnabled = false
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            precondition(!panel.isVisible && panel.parent == nil)
            preferences.desktopClawdEnabled = true
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            store.clawdVisiting = true; store.clawdTrickID = "fixture"
            let scene = store.clawdPlay.begin(primary: "fixture", action: .carry)
            store.clawdPlay.update(1, session: scene)
            pet.onDragStart?(); pet.onDrag?(CGPoint(x: 100, y: 100))
            precondition(preferences.desktopClawdDetached && panel.parent == nil)
            precondition(!store.clawdVisiting && store.clawdTrickID == nil && store.clawdTrickProgress == 0 && store.clawdPlay.primaryID == nil)
            precondition(panel.contentView === pet && pet.artwork === artwork, "Detaching recreated the actor or its SVG timeline")
            precondition(panel.frame.size == originalSize, "Dragging out changed character size")
            let mouse = pointer
            window.setFrame(CGRect(x: mouse.x-150, y: mouse.y-110, width: 300, height: 220), display: true)
            window.orderFrontRegardless()
            try! await Task.sleep(for:.milliseconds(120))
            let accepted=controller.canDropInMainWindow
            pet.onDragEnd?()
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            precondition(!preferences.desktopClawdDetached && panel.parent === window,"Visible initial drop rejected: accepted=\(accepted), detached=\(preferences.desktopClawdDetached), parent=\(String(describing:panel.parent)), allowed=\(store.clawdAllowed), appHidden=\(app.isHidden), mouse=\(NSEvent.mouseLocation), content=\(window.convertToScreen(anchor.convert(anchor.bounds,to:nil))), visible=\(window.isVisible), activeSpace=\(window.isOnActiveSpace), occlusion=\(window.occlusionState.rawValue), hit=\(NSWindow.windowNumber(at:NSEvent.mouseLocation,belowWindowWithWindowNumber:panel.windowNumber)), main=\(window.windowNumber)")
            precondition(panel.contentView === pet && pet.artwork === artwork, "Docking recreated the actor")
            precondition(panel.frame.size == originalSize, "Docking changed character size")
            // The return stays on the same actor, remains attached while its
            // parent moves, makes contact, then clears its transient transforms.
            let releaseFrame = panel.frame
            var sawTravel = false, sawDust = false
            window.setFrameOrigin(CGPoint(x:window.frame.minX+20,y:window.frame.minY+10))
            for _ in 0..<75 {
                try! await Task.sleep(for:.milliseconds(20))
                sawTravel = sawTravel || panel.frame.origin != releaseFrame.origin
                sawDust = sawDust || pet.landingDust != nil
                precondition(panel.parent === window && panel.contentView === pet)
            }
            precondition(sawTravel, "The returned pet snapped directly to its anchor")
            if preferences.motion != "reduced" && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                precondition(sawDust, "The return skipped its landing contact")
            }
            precondition(pet.landingDust == nil, "Landing dust remained after recovery")
            let landingAnchor=window.convertToScreen(anchor.convert(anchor.bounds,to:nil))
            precondition(abs(panel.frame.midX-landingAnchor.midX)<1 && abs(panel.frame.minY-(landingAnchor.minY-panel.frame.width/10))<1,"Landing missed the moved composer anchor")
            pet.onDragStart?()
            pet.onDrag?(CGPoint(x:panel.frame.minX-90,y:panel.frame.minY+100));pet.onDragEnd?()
            try! await Task.sleep(for:.milliseconds(100))
            pet.onDragStart?()
            let grabbedFrame = panel.frame
            try! await Task.sleep(for:.milliseconds(220))
            precondition(panel.parent == nil && panel.frame == grabbedFrame && pet.landingDust == nil,"An interrupted landing moved the grabbed actor")
            pet.onDragEnd?()
            preferences.motion = "reduced"
            try! await Task.sleep(for:.milliseconds(80))
            precondition(pet.landingDust == nil && abs(panel.frame.midX-landingAnchor.midX)<1,"Reduced motion left a half-finished return")
            preferences.motion = "system"
            store.switchMode(.code)
            precondition(!preferences.desktopClawdDetached)
            window.close()
            precondition(!preferences.desktopClawdDetached && panel.parent == nil && !panel.isVisible, "Closing a docked window created an unsolicited desktop pet")
            window.orderFrontRegardless()
            preferences.clawdDockAnchorChanged?(anchor, .assistant, false, false, nil)
            pet.onDragStart?()
            window.setFrameOrigin(CGPoint(x: -5000, y: -5000))
            pet.onDrag?(CGPoint(x: 100, y: 100)); pet.onDragEnd?()
            precondition(preferences.desktopClawdDetached && panel.parent == nil && panel.frame.size == originalSize)
            window.close()
            precondition(preferences.desktopClawdDetached && panel.isVisible, "Closing the app window hid an explicitly detached companion")
            // The old frame is not a live drop target while closed or hidden.
            window.setFrame(CGRect(x:mouse.x-150,y:mouse.y-110,width:300,height:220),display:true)
            for _ in 0..<2 {
                pet.onDragStart?();pet.onDrag?(panel.frame.origin);pet.onDragEnd?()
                precondition(preferences.desktopClawdDetached && panel.parent == nil && !window.isVisible,"Dropped into a hidden window's stale rectangle")
            }
            window.orderFrontRegardless();try! await Task.sleep(for:.milliseconds(120))
            let cover=NSWindow(contentRect:window.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            cover.isReleasedWhenClosed=false;cover.level = .floating;cover.backgroundColor = .white;cover.orderFrontRegardless()
            try! await Task.sleep(for:.milliseconds(100))
            pet.onDragStart?();pet.onDrag?(panel.frame.origin)
            precondition(!preferences.clawdDropTargetActive,"A covered main window advertised a drop target")
            pet.onDragEnd?()
            precondition(preferences.desktopClawdDetached && panel.parent == nil,"A covering window allowed ghost docking")
            cover.orderOut(nil)
            window.miniaturize(nil)
            for _ in 0..<10 { if window.isMiniaturized { break };try! await Task.sleep(for:.milliseconds(100)) }
            precondition(window.isMiniaturized,"Fixture did not minimize")
            pet.onDragStart?();pet.onDrag?(panel.frame.origin);pet.onDragEnd?()
            precondition(preferences.desktopClawdDetached && panel.parent == nil,"A minimized window accepted a drop")
            window.deminiaturize(nil);window.orderOut(nil)
            controller.stop(); defaults.removePersistentDomain(forName: suite)
            print("PASS: cold start hides loading pet and defaults to Chat; ready Chat restores remembered detached pet; same actor drag; no closed/hidden/covered/minimized ghost docking; visible drop; task projection and scope cleanup")
            app.terminate(nil)
        }
        app.run()
    }
}
