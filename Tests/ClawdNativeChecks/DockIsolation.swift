import AppKit
import Combine
import PiKit
@testable import Plaude

@main struct DockIsolationChecks {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let suite="local.plaude.dock-isolation."+UUID().uuidString;let defaults=UserDefaults(suiteName:suite)!
   let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=true;prefs.desktopClawdDetached=false;prefs.clawdSounds=false
   let store=AppStore(starting:false,defaults:defaults);store.isConnected=true;store.mode = .chat;store.draft="Main draft stays"
   var publications=0
   let observer=store.objectWillChange.sink { publications += 1 }
   let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults)
   try! await Task.sleep(for:.milliseconds(700));let settled=publications
   let bubble=app.windows.first{$0.identifier?.rawValue=="PlaudeClawdBubble"} as! ClawdBubbleWindow
   var closes=0;bubble.onInteractionChange={ closes += 1 }
   for _ in 0..<100 { bubble.hide() }
   try! await Task.sleep(for:.milliseconds(1200))
   precondition(publications-settled<=2 && closes==0,"Hidden companion published a self-sustaining close loop")
   precondition(!bubble.isVisible && store.draft=="Main draft stays" && store.sessionID==nil && !store.clawdInteractionHeld)
   controller.stop();observer.cancel();defaults.removePersistentDomain(forName:suite)
   print("PASS: docked Chat settles without notification feedback; 100 repeated hides emit no close event; native main draft/session unchanged")
   app.terminate(nil)
  };app.run()
 }
}
