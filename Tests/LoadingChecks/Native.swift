import SwiftUI
import AppKit

@MainActor final class LoadingState: ObservableObject {
    @Published var loading = true
    @Published var dark = false
    @Published var region = false
    @Published var reduced = false
    @Published var failed = false
    @Published var compactVariant: SparkLoadingView.Variant?
}
struct Scene: View {
    @ObservedObject var model: LoadingState
    var body: some View {
        Group {
            if let variant = model.compactVariant {
                SparkLoadingView(active: model.loading, size: 16, tint: Theme.clay, variant: variant)
                    .frame(width: 20, height: 20)
            } else if model.region {
                VStack(spacing:0) {
                    HStack { Text("连接器").font(.system(size:28,weight:.semibold)); Spacer(); Text("发现    添加") }
                        .foregroundStyle(.gray).padding(.horizontal,24).frame(height:96)
                    LoadingContentRegion(active:model.loading) {
                        ScrollView {
                            VStack(alignment:.leading,spacing:16) {
                                Text(model.failed ? "无法加载连接器" : "已连接的工具").foregroundStyle(.gray)
                                EnabledProbe()
                                RoundedRectangle(cornerRadius:10).fill(Color(red:0.2,green:0.5,blue:0.8)).frame(height:64)
                            }.padding(.horizontal,24).padding(.bottom,24)
                        }
                    }
                }
            } else {
                Color.clear.overlay { SparkLoadingView(active:model.loading,label:"正在加载",size:44,fillsRegion:true) }
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(model.dark ? Color(red:0.12,green:0.12,blue:0.12) : Color(red:0.94,green:0.93,blue:0.90))
            .environment(\.plaudeReduceMotion,model.reduced)
    }
}

private struct EnabledProbe: NSViewRepresentable {
    @Environment(\.isEnabled) private var enabled
    func makeNSView(context: Context) -> NSButton { NSButton() }
    func updateNSView(_ button: NSButton, context: Context) { button.isEnabled = enabled }
}

@main struct NativeLoadingChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        let showWindow = CommandLine.arguments.contains("--show-window")
        app.setActivationPolicy(showWindow ? .accessory : .prohibited)
        let state = LoadingState(),view = NSHostingView(rootView:Scene(model:LoadingState()))
        view.rootView = Scene(model:state)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:480,height:320),styleMask:[.titled],backing:.buffered,defer:false)
        window.title = "Plaude Loading Regression"
        window.contentView = view
        if showWindow { window.orderFrontRegardless() }
        Task { @MainActor in
            var report:[String:Any] = [:]
            @MainActor func findButton(_ node: NSView) -> NSButton? {
                if let button = node as? NSButton { return button }
                return node.subviews.lazy.compactMap { findButton($0) }.first
            }
            @MainActor func capture(_ phase: String) -> Int {
                view.layoutSubtreeIfNeeded()
                let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                view.cacheDisplay(in:view.bounds,to:bitmap)
                if let png = bitmap.representation(using:.png,properties:[:]) { try? png.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/rea/loading-native-"+phase+".png")) }
                var ink = 0, whitePixels = 0, contentPixels = 0
                var minX = bitmap.pixelsWide, minY = bitmap.pixelsHigh, maxX = 0, maxY = 0
                let scale = Double(bitmap.pixelsWide) / view.bounds.width
                let pixelStep = max(1, Int(scale.rounded()))
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: pixelStep) { for x in stride(from: 0, to: bitmap.pixelsWide, by: pixelStep) {
                    guard let c=bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else { continue }
                    let red=c.redComponent,green=c.greenComponent,blue=c.blueComponent
                    if red>0.985 && green>0.985 && blue>0.985 { whitePixels += 1 }
                    if c.alphaComponent>0.5 && red>green*1.25 && green>blue*1.15 {
                        ink += 1; minX = min(minX,x); maxX = max(maxX,x); minY = min(minY,y); maxY = max(maxY,y)
                    }
                    if blue>red*1.5 && green>red*1.3 { contentPixels += 1 }
                } }
                let center = [Double(minX+maxX)/2/scale,Double(minY+maxY)/2/scale]
                let expected = [view.bounds.width/2,(view.bounds.height+96)/2]
                let centered = ink>0 && abs(center[0]-expected[0])<4 && abs(center[1]-expected[1])<4
                report[phase] = ["ink":ink,"whitePixels":whitePixels,"contentPixels":contentPixels,"bounds":[minX,minY,maxX,maxY],"widthPoints":Double(maxX-minX)/scale,"center":center,"expectedRegionCenter":expected,"centeredInRegion":centered]
                if whitePixels>0 { report["whiteBackgroundFailure"] = true }
                return ink
            }
            try? await Task.sleep(for:.milliseconds(310));let entrance = capture("entrance")
            try? await Task.sleep(for:.milliseconds(900));let waiting = capture("waiting")
            state.loading = false
            try? await Task.sleep(for:.milliseconds(120));let exiting = capture("exit")
            try? await Task.sleep(for:.milliseconds(600));let finished = capture("finished")
            state.loading = true
            try? await Task.sleep(for:.milliseconds(500))
            state.loading = false
            try? await Task.sleep(for:.milliseconds(100))
            state.loading = true
            try? await Task.sleep(for:.milliseconds(550));let resumed = capture("resumed")
            state.loading = false
            try? await Task.sleep(for:.milliseconds(650));let resumedFinish = capture("resumed-finished")
            state.dark = true; state.loading = true
            try? await Task.sleep(for:.milliseconds(650));let dark = capture("dark")
            state.loading = false
            try? await Task.sleep(for:.milliseconds(650));let darkFinish = capture("dark-finished")
            state.dark = false; state.region = true; state.loading = true
            try? await Task.sleep(for:.milliseconds(650));let region = capture("region-waiting")
            window.setContentSize(NSSize(width:900,height:640))
            try? await Task.sleep(for:.milliseconds(200));let resized = capture("region-resized")
            let interactionBlockedDuringLoading = findButton(view)?.isEnabled == false
            let revealStart = ProcessInfo.processInfo.systemUptime
            state.loading = false
            while findButton(view)?.isEnabled != true && ProcessInfo.processInfo.systemUptime - revealStart < 0.40 {
                try? await Task.sleep(for: .milliseconds(10))
            }
            let regionInteractionBeforeExit = interactionBlockedDuringLoading && findButton(view)?.isEnabled == true
                && ProcessInfo.processInfo.systemUptime - revealStart < 0.40
            _ = capture("region-exit")
            try? await Task.sleep(for:.milliseconds(650));let regionFinished = capture("region-finished")
            state.loading = true
            try? await Task.sleep(for:.milliseconds(50));state.loading = false
            try? await Task.sleep(for:.milliseconds(400));let quick = capture("region-quick")
            state.loading = true
            try? await Task.sleep(for:.milliseconds(650));state.loading = false
            try? await Task.sleep(for:.milliseconds(100));state.loading = true
            try? await Task.sleep(for:.milliseconds(550));let regionResumed = capture("region-resumed")
            state.failed = true;state.loading = false
            try? await Task.sleep(for:.milliseconds(750));let errorFinished = capture("region-error")
            state.dark = true;state.loading = true
            try? await Task.sleep(for:.milliseconds(650));let regionDark = capture("region-dark")
            state.loading = false
            try? await Task.sleep(for:.milliseconds(750));_ = capture("region-dark-finished")
            state.reduced = true;state.loading = true
            try? await Task.sleep(for:.milliseconds(300));let reduced = capture("region-reduced")
            state.loading = false
            try? await Task.sleep(for:.milliseconds(80));let reducedFinished = capture("region-reduced-finished")
            state.compactVariant = .inline; state.reduced = false; state.loading = true
            window.setContentSize(NSSize(width: 480, height: 320))
            try? await Task.sleep(for: .milliseconds(430)); let inline = capture("inline-active")
            state.loading = false
            try? await Task.sleep(for: .milliseconds(75)); let inlineFinished = capture("inline-finished")
            state.compactVariant = .action
            state.loading = true
            try? await Task.sleep(for: .milliseconds(430)); let action = capture("action-active")
            state.loading = false
            try? await Task.sleep(for: .milliseconds(75)); let actionFinished = capture("action-finished")
            state.loading = true
            try? await Task.sleep(for: .milliseconds(45)); state.loading = false
            try? await Task.sleep(for: .milliseconds(100)); let compactQuick = capture("compact-quick")

            let hidden = ["region-waiting","region-resized","region-resumed","region-dark","region-reduced"].allSatisfy { (report[$0] as? [String:Any])?["contentPixels"] as? Int == 0 }
            let revealed = ["region-finished","region-quick","region-error","region-dark-finished","region-reduced-finished"].allSatisfy { ((report[$0] as? [String:Any])?["contentPixels"] as? Int ?? 0)>1000 }
            let centered = ["region-waiting","region-resized","region-dark"].allSatisfy { (report[$0] as? [String:Any])?["centeredInRegion"] as? Bool == true }
            let reducedFullMark = ((report["region-reduced"] as? [String:Any])?["widthPoints"] as? Double ?? 0) >= 32
            let compactPassed = inline > 0 && action > 0 && inlineFinished == 0 && actionFinished == 0 && compactQuick == 0
            let success = dark>0 && darkFinish==0 && entrance>0 && waiting>0 && exiting>0 && finished==0 && resumed>0 && resumedFinish==0 && region>0 && resized>0 && regionFinished==0 && quick==0 && regionResumed>0 && errorFinished==0 && regionDark>0 && reduced>0 && reducedFinished==0 && reducedFullMark && hidden && revealed && centered && regionInteractionBeforeExit && compactPassed && report["whiteBackgroundFailure"] == nil
            report["reducedMotionShowsFullStaticMark"] = reducedFullMark
            report["contentHiddenWhileLoading"] = hidden
            report["contentEnabledBeforeRegionalContractionEnds"] = regionInteractionBeforeExit
            report["inlineAndActionShowAndReleaseWithoutExitTail"] = compactPassed
            report["contentRevealedAfterSuccessErrorAndCancellation"] = revealed
            report["regionCenteredBeforeAndAfterResize"] = centered
            report["passed"] = success
            if let data=try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]) {try? data.write(to:URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/rea/loading-native-validation.json"))}
            print("Native loading checks: \(success ? "completed" : "FAILED"); viewport centering: \(centered), hidden during loading: \(hidden), content handoff: \(revealed), input before contraction ends: \(regionInteractionBeforeExit), compact variants: \(compactPassed)");exit(success ? 0:1)
        }
        app.run()
    }
}
