import AppKit
import ScreenCaptureKit
import PiKit
@testable import Plaude

@main struct ScreenShareLifecycleChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:"Artifacts/shared-screen-rootcause-20261118")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let target=NSWindow(contentRect:NSRect(x:80,y:160,width:620,height:350),styleMask:[.titled],backing:.buffered,defer:false)
        target.title="Owned sharing lifecycle";target.isReleasedWhenClosed=false
        target.contentView=NSTextField(labelWithString:"Only synthetic fixture — 837291")
        target.orderFront(nil)
        let share=ClawdScreenShare();var presentations=0
        share.presentPicker={_ in presentations+=1}
        defer { share.endCall();target.orderOut(nil) }
        func settle() async { try? await Task.sleep(for:.milliseconds(100)) }
        func wait(_ name:String,_ predicate:()->Bool) async throws {
            for _ in 0..<250 { if predicate() {return};try await Task.sleep(for:.milliseconds(20)) }
            throw RPCError("Timeout: "+name)
        }
        guard #available(macOS 14.4,*) else { throw RPCError("Current-process capture requires macOS 14.4") }
        let content=try await SCShareableContent.currentProcess
        guard let own=content.windows.first(where:{$0.windowID == UInt32(target.windowNumber)}) else { throw RPCError("Owned window unavailable") }
        let filter=SCContentFilter(desktopIndependentWindow:own)
        share.beginCall();share.choose()
        share.contentSharingPicker(.shared,didUpdateWith:filter,for:nil)
        try await wait("initial real stream",{share.phase == .sharing && share.observation != nil})
        let firstStream=share.stream!,firstGeneration=share.generation,firstObserver=share.pickerObserver!
        // Reselecting the same exact source must not tear down/recreate the
        // stream or revoke the capture's input identity.
        share.choose();share.contentSharingPicker(.shared,didUpdateWith:filter,for:firstStream)
        try await wait("same-source selection settles",{share.phase == .sharing && !share.choosing && share.observation != nil})
        let sameSourceKeptStream=share.stream === firstStream && share.generation == firstGeneration
        // A callback from an unrelated old stream cannot consume this picker.
        share.choose();let unrelated=SCStream(filter:filter,configuration:ClawdScreenShare.configuration(for:filter),delegate:nil)
        share.contentSharingPicker(.shared,didUpdateWith:filter,for:unrelated)
        await settle()
        let unrelatedRejected=share.choosing && share.stream === firstStream
        share.contentSharingPicker(.shared,didCancelFor:firstStream);await settle()
        // The system log's -3817 accompanies an EMPTY selection/explicit stop,
        // not a promised replacement. Never remain in choosing without pixels.
        share.choose()
        share.stream(firstStream,didStopWithError:NSError(domain:SCStreamErrorDomain,code:SCStreamError.Code.userStopped.rawValue))
        await settle()
        let stoppedCleanly = !share.choosing && !share.sharing && share.source == nil && share.observation == nil
        share.contentSharingPicker(.shared,didUpdateWith:filter,for:firstStream);await settle()
        let stoppedNotRevived = !share.sharing && share.source == nil
        share.choose();share.contentSharingPicker(.shared,didUpdateWith:filter,for:nil)
        try await wait("restart after empty selection",{share.phase == .sharing && share.observation != nil})
        let restarted=share.sharing
        share.stop();share.contentSharingPicker(.shared,didUpdateWith:filter,for:nil);await settle()
        let nilCallbackRejected = !share.sharing && share.source == nil
        share.endCall();share.beginCall();share.choose()
        firstObserver.contentSharingPicker(.shared,didUpdateWith:filter,for:nil)
        await settle()
        let oldCallRejected = !share.sharing && share.choosing
        share.pickerObserver!.contentSharingPicker(.shared,didUpdateWith:filter,for:nil)
        try await wait("new observer starts current call",{share.phase == .sharing && share.observation != nil})
        // Genuine source changes update the actual stream in place, while
        // frame generation changes and old pixels are revoked.
        let second=NSWindow(contentRect:NSRect(x:740,y:160,width:480,height:300),styleMask:[.titled],backing:.buffered,defer:false)
        second.title="Other owned source";second.isReleasedWhenClosed=false;second.orderFront(nil)
        defer { second.orderOut(nil) }
        let updatedContent=try await SCShareableContent.currentProcess
        guard let other=updatedContent.windows.first(where:{$0.windowID == UInt32(second.windowNumber)}) else { throw RPCError("Other owned source missing") }
        let prior=share.stream!,priorGeneration=share.generation
        share.choose();share.pickerObserver!.contentSharingPicker(.shared,didUpdateWith:SCContentFilter(desktopIndependentWindow:other),for:prior)
        try await wait("actual stream updates to other source",{share.phase == .sharing && share.observation != nil && share.source?.windowID == second.windowNumber})
        let inPlaceChange=share.stream === prior && share.generation != priorGeneration
        share.stop();share.choose()
        // Both callbacks arrive before the first async startup can install an
        // output/start the stream. The replacement must still start it once.
        share.selected(filter,for:nil)
        let unstarted=share.stream!
        share.selected(SCContentFilter(desktopIndependentWindow:other),for:unstarted)
        try await wait("replacement during first startup",{share.phase == .sharing && share.observation != nil && share.source?.windowID == second.windowNumber})
        let rapidStartup=share.stream === unstarted
        let report:[String:Any]=["sameSourceKeptStream":sameSourceKeptStream,"unrelatedStreamRejected":unrelatedRejected,"userStopClearedPicker":stoppedCleanly,"stoppedStreamNotRevived":stoppedNotRevived,"restarted":restarted,"unsolicitedNilRejected":nilCallbackRejected,"oldCallObserverRejected":oldCallRejected,"newSourceUpdatedStreamInPlace":inPlaceChange,"replacementDuringStartup":rapidStartup,"actualOwnWindowCaptured":true,"systemPickerUI":false,"modelCalled":false]
        try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys,.prettyPrinted]).write(to:folder.appendingPathComponent("lifecycle.json"))
        precondition(sameSourceKeptStream && unrelatedRejected && stoppedCleanly && stoppedNotRevived && restarted && nilCallbackRejected && oldCallRejected && inPlaceChange && rapidStartup,"Sharing lifecycle lost source/stream/request ownership: \(report)")
        print("PASS: actual stream reuse, exact picker identity, user-stop revocation and restart")
    }
}
