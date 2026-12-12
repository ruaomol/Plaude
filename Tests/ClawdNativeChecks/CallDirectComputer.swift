import AppKit
import Foundation
import PiKit

@MainActor final class DirectControlTarget: NSObject {
    let input=NSTextField(string:"")
    let output=NSButton(title:"Ready",target:nil,action:nil)
    @objc func submit(_ sender:Any?) { output.title="VERIFIED "+input.stringValue }
}

@main struct CallDirectComputerChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        let target=DirectControlTarget()
        let window=NSWindow(contentRect:CGRect(x:180,y:180,width:440,height:200),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.title="Plaude direct input QA"
        target.input.frame=CGRect(x:30,y:120,width:370,height:28);target.input.setAccessibilityLabel("验收输入")
        target.output.frame=CGRect(x:30,y:30,width:370,height:24)
        let button=NSButton(title:"提交验收",target:target,action:#selector(DirectControlTarget.submit(_:)))
        button.frame=CGRect(x:30,y:74,width:140,height:30)
        for view in [target.input,button,target.output] { window.contentView!.addSubview(view) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(target.input)
        Task { @MainActor in
            do {
                let pid=ProcessInfo.processInfo.processIdentifier, wid=window.windowNumber
                let appName=ProcessInfo.processInfo.processName
                let data=try await Task.detached {
                    let process=Process(), pipe=Pipe()
                    process.executableURL=PiRuntime.root.appendingPathComponent("venv/bin/python")
                    process.arguments=[URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Scripts/check-call-direct-computer.py").path,String(pid),String(wid),appName]
                    process.environment=PiRuntime.environment()
                    process.standardOutput=pipe
                    try process.run()
                    DispatchQueue.global().asyncAfter(deadline:.now()+45) { if process.isRunning { process.terminate() } }
                    let data=pipe.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
                    guard process.terminationStatus==0 else { throw RPCError("Direct native control failed: "+String(decoding:data,as:UTF8.self)) }
                    return data
                }.value
                precondition(target.output.title.hasPrefix("VERIFIED NATIVE_"),"Native inputs did not change the actual AppKit view")
                let report = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Artifacts/call-direct-controls-20261025/native-computer.json")
                try FileManager.default.createDirectory(at:report.deletingLastPathComponent(),withIntermediateDirectories:true)
                try data.write(to:report)
                window.orderOut(nil)
                print("PASS: actual native capture, mouse click, keyboard type, AX follow-up and AppKit result; original permissions; synthetic window only")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        }
        app.run()
        withExtendedLifetime(target) {}
    }
}
