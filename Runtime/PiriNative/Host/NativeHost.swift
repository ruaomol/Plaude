import AppKit
import Foundation

/// Line-delimited transport only. Piri still owns all UI targeting,
/// observations, receipts, turn scoping and tool implementations.
@MainActor @main final class NativeHost {
    typealias Row = [String:Any]
    static let names = PiriToolCatalog.all.map(\.name)
    static func catalog() -> [Row] {
        PiriToolCatalog.all.map { tool in
            return ["name": tool.name, "label": tool.label, "description": tool.description, "parameters": tool.parameters]
        }
    }
    static func send(_ row:Any) {
        guard var data=try? JSONSerialization.data(withJSONObject:row,options:.sortedKeys) else { return }
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
    static func main() {
        if CommandLine.arguments.dropFirst().first=="--plaude-catalog" { send(catalog());return }
        guard CommandLine.arguments.dropFirst().first=="--plaude-native-host" else {exit(2)}
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let host=NativeHost()
        // Gracefully cancel the owned original tool turn (including Ego task
        // space and orange feedback) when Plaude disconnects this same host.
        signal(SIGPIPE, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let termination=DispatchSource.makeSignalSource(signal:SIGTERM,queue:.main)
        termination.setEventHandler { host.shutdown() }
        termination.resume()
        defer { termination.cancel() }
        DispatchQueue.global(qos:.userInitiated).async {
            while let line=readLine() {
                DispatchQueue.main.async { host.receive(line) }
            }
            DispatchQueue.main.async { host.shutdown() }
        }
        NSApp.run()
    }

    let box = DesktopToolbox()
    var owner:UUID?
    var request=""
    var foreground:NSRunningApplication?
    var music=PiriMusicRouting.Session()
    var turn:PiriMusicRouting.Turn?
    var task:Task<Void,Never>?
    var token=UUID()
    var lastWindow:PiriDesktopWindow?
    var closing = false
    func endTurn(cancelled: Bool) {
        token = UUID()
        task?.cancel()
        task = nil
        if let owner {
            box.endTurn(owner, cancelled: cancelled)
        }
        owner = nil
        turn = nil
        lastWindow = nil
        request = ""
        foreground = nil
    }

    func shutdown() {
        guard !closing else { return }
        closing = true
        endTurn(cancelled: true)
        Task { await box.reset(); exit(0) }
    }

    // Piri binds labels on demand. Numeric targets may repeat the observed
    // app/window as assertions, never as a request to retarget the input.
    func desktopArguments(_ args: Row, owner: UUID) -> Row? {
        if PiriToolCatalog.usesFreshDesktopLabel(args) { return args }
        guard ["app","window_id","scope"].contains(where: { args[$0] != nil }) else { return args }
        guard let window = lastWindow, window.application != nil,
              box.desktop.selectedApplication?.processIdentifier == window.pid,
              box.desktop.observedWindowID(for: owner) == window.windowID else { return nil }
        if let app = args["app"] {
            guard let name = app as? String,
                  (try? NativeAppControl().resolveURL(named: name).bundleID) == window.bundleID else { return nil }
        }
        if let id = args["window_id"], id as? Int != window.windowID { return nil }
        if let scope = args["scope"] {
            switch scope as? String {
            case "conversation": guard turn?.previousWindow == window else { return nil }
            case "foreground": guard foreground?.processIdentifier == window.pid else { return nil }
            default: return nil
            }
        }
        return args.filter { !["app","window_id","scope"].contains($0.key) }
    }

    func receive(_ line:String) {
        guard !closing else { return }
        guard line.utf8.count<=96_000,let row=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? Row,
              let id=row["id"] as? String, let raw=row["owner"] as? String,let key=UUID(uuidString:raw) else {
            Self.send(["id":"","ok":false,"error":"Invalid worker request"]);return
        }
        func failure(_ text:String) {Self.send(["id":id,"ok":false,"error":text])}
        func respond(_ result:Row) {Self.send(["id":id,"ok":true,"result":result])}
        let op=row["op"] as? String
        if op=="begin" {
            guard owner==nil,task==nil,let text=row["request"] as? String,
                  !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.count<=4096 else {failure("Invalid or busy turn");return}
            owner=key;request=text;foreground=NSWorkspace.shared.frontmostApplication
            let bundle=foreground?.bundleIdentifier
            let route=music.route(text,foreground:PiriMusicRouting.player(forBundleID:bundle))
            turn=route
            var context:[String]=[]
            if let previous = route.previousWindow, previous.application != nil {
                context.append("本对话最近核对的桌面窗口：\(previous.name) · window \(previous.windowID)。继续时用 desktop_observe(scope=conversation) 取得当前控件。")
            }
            if let browser = box.browserContext { context.append(browser) }
            if PiriDesktopRoute.requiresForeground(text, foregroundBundleID: bundle) {
                context.append(PiriDesktopRoute.contextLine)
            }
            if route.usesDesktop { context.append(PiriDesktopRoute.musicDestinationLine) }
            if route.refersToPlayback { context.append(PiriDesktopRoute.playbackReferenceLine) }
            respond(["context":context.joined(separator:"\n")]);return
        }
        guard owner==key else {failure("Inactive native turn");return}
        if op=="cancel" {endTurn(cancelled: true);respond([:]);return}
        guard task==nil else {failure("One call at a time");return}
        if op=="finish" {
            endTurn(cancelled: false)
            respond([:]);return
        }
        guard op=="call",let name=row["name"] as? String,Self.names.contains(name),
              let args=row["args"] as? Row,let turn else {failure("Invalid native call");return}
        guard let approved = row["approved"] as? NSNumber,
              CFGetTypeID(approved) == CFBooleanGetTypeID(), approved.boolValue else {
            respond(["ok": false, "text": "本轮操作已撤回。", "frame": "unchanged"]); return
        }
        if name == "local_files", !permittedFile(args["action"] as? String ?? "", args) {
            respond(["ok": false, "text": "该文件不在本次指定的只读范围内。", "frame": "unchanged"]); return
        }
        var checked = args
        if name == "desktop_action" {
            guard let bound = desktopArguments(args, owner: key) else {
                respond(["ok": false, "text": "目标与本轮观察的窗口不一致，请重新观察。", "frame": "unchanged"]); return
            }
            checked = bound
        } else if name == "desktop_observe", args["mode"] as? String == "ax", args["read_text"] as? Bool == true {
            checked["mode"] = "auto" // OCR requires pixels in addition to the AX tree.
        }
        let generation=token
        task=Task { @MainActor [self] in
            let valid = { self.owner==key && self.token==generation && !Task.isCancelled }
            guard valid() else {return}
            let result=await box.handle(name,checked,owner:key,request:request,foreground:foreground,
                                         musicPlayer:turn.player,previousWindow:turn.previousWindow,
                                         answerLanguage:PiriReplyLanguage.detect(in:request),valid:valid)
            guard valid() else {return}
            music.apply(result)
            var answer:Row=["ok":result.ok,"text":result.modelText,"frame":result.desktopFrameChange.rawValue,
                            "desktopInputNeedsReview":result.desktopInputNeedsReview]
            if let window=result.desktopWindow {
                lastWindow=window
                answer["windowPID"]=Int(window.pid);answer["windowID"]=window.windowID
                answer["desktopWindow"]=["pid":Int(window.pid),"windowID":window.windowID,"bundleID":window.bundleID,
                                         "name":window.name,"processStart":window.processStart.timeIntervalSince1970]
            }
            if let image=result.image {answer["image"]=image.base64EncodedString();answer["imageMIME"]=result.imageMIME}
            if let final=result.completedTurnReply {answer["completedTurnReply"]=final}
            task=nil;respond(answer)
        }
    }
}

