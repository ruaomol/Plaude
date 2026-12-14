import PiKit
import AppKit
import WebKit

/// Actual Orb Cordis trail + confirm documents. Native code owns capture and
/// destination identity; these pinned documents own drawing and adjustment UI.
@MainActor final class ClawdLassoSurface: NSView {
    var action: ((String, CGRect) -> Void)?
    var cancel: (() -> Void)?
    var annotation: ((CGRect) -> Void)?
    var geometry: ((CGRect) -> Void)?
    var allowsTranslation = true
    var allowsCuet = false
    var compactConfirmation = false
    var skin: ClawdProviderSkin = .plaude { didSet { applySkin() } }
    private var trail: LassoPage!
    private var confirm: LassoPage!
    private var identity = UUID().uuidString
    private var display = CGRect.zero
    private(set) var confirming = false
    override init(frame: NSRect) {
        super.init(frame: frame)
        trail = LassoPage(kind: "trail"); confirm = LassoPage(kind: "confirm")
        for page in [trail!, confirm!] {
            page.web.frame = bounds; page.web.autoresizingMask = [.width, .height]
            addSubview(page.web)
            page.message = { [weak self] message in self?.receive(message) }
        }
        confirm.web.isHidden = true
    }
    required init?(coder: NSCoder) { nil }
    private func applySkin() {
        trail?.setSkin(skin)
        confirm?.setSkin(skin)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { confirming ? super.hitTest(point) : nil }
    func begin(display: CGRect, point: CGPoint?) {
        identity = UUID().uuidString; self.display = display; confirming = false
        confirm.web.isHidden = true; trail.web.isHidden = false
        applySkin()
        confirm.emit("invalidate",["identity":identity])
        trail.emit("show", ["identity": identity, "display": json(display), "point": point.map { json($0) as Any } ?? NSNull(), "ball": ["length": 26]])
    }
    func point(_ point: CGPoint) { trail.emit("point", json(point)) }
    func finish(points: [CGPoint], region: CGRect?, dark: Bool) {
        applySkin()
        trail.emit(region == nil ? "reject" : "fade", points.map(json))
        guard let region else { return }
        confirming = true; confirm.web.isHidden = false
        confirm.emit("show", ["identity": identity, "display": json(display), "rect": json(region), "dark": dark, "locale": InterfaceLanguage.current == "en-US" ? "en" : "zh"])
        confirm.emit("options", ["allowsTranslation":allowsTranslation, "allowsCuet":allowsCuet, "compact":compactConfirmation])
    }
    func result(ok: Bool, action: String = "", message: String = "") {
        confirm.emit("result", ["ok": ok, "action": action, "message": message])
    }
    func end() {
        identity = UUID().uuidString; confirming = false
        trail.emit("show", ["display": json(display)])
        trail.emit("invalidate",["identity":identity]);confirm.emit("invalidate",["identity":identity])
        trail.web.isHidden = true; confirm.web.isHidden = true
    }
    private func receive(_ value: [String: Any]) {
        guard value["identity"] as? String == identity else { return }
        if value["event"] as? String == "cancel" { cancel?(); return }
        if confirming, let event = value["event"] as? String, ["annotation", "geometry"].contains(event),
           let raw = value["payload"] as? [String: Double], let x = raw["x"], let y = raw["y"],
           let w = raw["width"], let h = raw["height"], [x,y,w,h].allSatisfy(\.isFinite), w >= 1, h >= 1 {
            let rect = CGRect(x:x,y:y,width:w,height:h)
            guard display.insetBy(dx:-0.5,dy:-0.5).contains(rect) else { return }
            let local = rect.offsetBy(dx:-display.minX,dy:-display.minY)
            if event == "annotation" { annotation?(local) } else { geometry?(local) }
            return
        }
        guard confirming, !compactConfirmation, value["event"] as? String == "action", let payload = value["payload"] as? [String: Any],
              let name = payload["action"] as? String, ["send", "translate", "copy", "cuet"].contains(name),
              let raw = payload["rect"] as? [String: Double], let x = raw["x"], let y = raw["y"],
              let w = raw["width"], let h = raw["height"], [x,y,w,h].allSatisfy(\.isFinite), w >= 1, h >= 1 else { return }
        let rect = CGRect(x:x,y:y,width:w,height:h)
        guard name != "translate" || allowsTranslation, name != "cuet" || allowsCuet else { return }
        guard display.insetBy(dx:-0.5,dy:-0.5).contains(rect) else { return }
        action?(name, rect.offsetBy(dx: -display.minX, dy: -display.minY))
    }
    private func json(_ point: CGPoint) -> [String: Double] { ["x": point.x, "y": point.y] }
    private func json(_ rect: CGRect) -> [String: Double] { ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height] }
}

@MainActor private final class LassoPage: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let web: WKWebView
    var message: (([String: Any]) -> Void)?
    private let file: URL
    private let nonce = UUID().uuidString
    private var ready = false
    private var pending: [(String, Any)] = []
    private var skin: ClawdProviderSkin = .plaude
    init(kind: String) {
        let source = PlaudeEdition.resourceRoot.appendingPathComponent("Resources/Companion/OrbCordis/Assets")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Companion/OrbCordis/Assets")
        let folder = bundled.flatMap { FileManager.default.fileExists(atPath:$0.appendingPathComponent("lasso-\(kind).html").path) ? $0 : nil } ?? source
        file = folder.appendingPathComponent("lasso-\(kind).html")
        let configuration = WKWebViewConfiguration(); configuration.websiteDataStore = .nonPersistent()
        let content = WKUserContentController(); configuration.userContentController = content
        web = WKWebView(frame:.zero,configuration:configuration)
        super.init()
        web.setValue(false,forKey:"drawsBackground"); web.navigationDelegate = self
        content.add(WeakLassoHandler(self),name:"plaudeLasso")
        let script = """
        (()=>{const callbacks={};let identity='';const send=(event,payload)=>window.webkit.messageHandlers.plaudeLasso.postMessage({nonce:'\(nonce)',identity,event,payload});
        const timeout=window.setTimeout.bind(window);window.setTimeout=(fn,delay,...args)=>{const scheduled=identity;return timeout(()=>{if(scheduled===identity)fn(...args)},delay)};
        const api={cancel:()=>send('cancel'),action:p=>send('action',p)};
        for(const event of ['Show','Point','Fade','Reject','Appearance','Result','Options'])api['on'+event]=fn=>callbacks[event.toLowerCase()]=fn;
        Object.defineProperty(window,'dshLasso',{value:{\(kind):api}});
        Object.defineProperty(window,'plaudeLassoIdentity',{get:()=>identity});
        Object.defineProperty(window,'plaudeLassoEmit',{value:(event,payload)=>{if(payload?.identity)identity=payload.identity;callbacks[event]?.(payload)}});
        })();
        """
        content.addUserScript(WKUserScript(source:script,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        if kind == "confirm" {
            let annotationScript = """
            (()=>{
              const selection=document.querySelector('#selection'),bar=document.querySelector('#bar');
              const region=()=>({x:selection.offsetLeft,y:selection.offsetTop,width:selection.offsetWidth,height:selection.offsetHeight});
              const send=(event)=>window.webkit.messageHandlers.plaudeLasso.postMessage({nonce:'\(nonce)',identity:window.plaudeLassoIdentity,event,payload:region()});
              const button=document.createElement('button');button.id='plaude-annotate';button.type='button';
              button.textContent=\(InterfaceLanguage.current.hasPrefix("en") ? "\"Annotate\"" : InterfaceLanguage.current.hasPrefix("ja") ? "\"描き込む\"" : "\"标注\"");
              button.addEventListener('click',event=>{event.stopPropagation();if(!document.querySelector('#send').disabled)send('annotation')});bar.prepend(button);
              const cuet=document.createElement('button');cuet.id='plaude-cuet';cuet.type='button';cuet.hidden=true;cuet.textContent='Cuet ↗';
              const primary=document.querySelector('#send');
              cuet.addEventListener('click',event=>{event.stopPropagation();if(!cuet.hidden&&!primary.disabled)window.dshLasso.confirm.action({action:'cuet',rect:region()})});
              primary.before(cuet);
              window.dshLasso.confirm.onOptions(payload=>{document.documentElement.classList.toggle('plaude-compact-selection',payload.compact===true);cuet.hidden=!payload.allowsCuet;document.querySelector('#translate').hidden=payload.allowsTranslation===false;window.dispatchEvent(new Event('resize'))});
              new MutationObserver(()=>{if(selection.offsetWidth>0)send('geometry');button.disabled=document.querySelector('#send').disabled}).observe(selection,{attributes:true,attributeFilter:['style']});
              new MutationObserver(()=>button.disabled=document.querySelector('#send').disabled).observe(document.querySelector('#send'),{attributes:true,attributeFilter:['disabled']});
            })();
            """
            content.addUserScript(WKUserScript(source:annotationScript,injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        }
        // Plaude deliberately has one crab, rather than Orb's extra satellite,
        // and adapts Orb's pinned confirm overlay to Claude's warm-paper chrome.
        let claudeLassoCSS = """
        #cursor-ball{display:none!important}
        :root{--dim:rgba(20,19,17,.42)!important;--accent:#d97757!important;--panel:rgba(250,249,245,.95)!important;--text:#141413!important;--muted:#5e5d59!important;--border:rgba(20,20,19,.12)!important;--button:transparent!important;--button-hover:rgba(20,20,19,.06)!important;--done:#2c7a5b!important;--error:#b8442a!important;--shadow:0 4px 16px rgba(20,19,17,.12)!important}
        :root[data-skin=codexDragon]{--accent:#465af4!important;--panel:rgba(252,252,255,.96)!important;--border:rgba(70,90,244,.22)!important}
        :root[data-skin=antigravityCat]{--accent:#7c3aed!important;--panel:rgba(255,255,255,.96)!important;--border:rgba(124,58,237,.22)!important}
        body.dark{--dim:rgba(10,10,10,.56)!important;--panel:rgba(36,35,34,.95)!important;--text:#f0efec!important;--muted:#a3a29a!important;--border:rgba(240,239,236,.15)!important;--button-hover:rgba(240,239,236,.09)!important;--shadow:0 6px 20px rgba(0,0,0,.32)!important}
        :root[data-skin=codexDragon] body.dark{--accent:#9ca6fc!important;--panel:rgba(34,36,44,.95)!important;--border:rgba(156,166,252,.28)!important}
        :root[data-skin=antigravityCat] body.dark{--accent:#c4b5fd!important;--panel:rgba(34,33,43,.95)!important;--border:rgba(196,181,253,.28)!important}
        .dim{transition:opacity .18s ease-out}
        #border{border:1.5px solid var(--accent)!important;box-shadow:inset 0 0 0 1px rgba(255,255,255,.55);border-radius:2px;animation:plaude-lasso-frame .2s cubic-bezier(.22,.75,.25,1)}
        .handle{width:10px!important;height:10px!important;border-radius:50%!important;border:1.75px solid var(--accent)!important;background:#faf9f5!important;box-shadow:0 1px 3px rgba(0,0,0,.18)!important;transition:transform 160ms cubic-bezier(.22,.75,.25,1),background-color 140ms ease-out}
        body.dark .handle{background:#1f1e1d!important}
        .handle:hover{transform:scale(1.22);background:var(--accent)!important}
        .plaude-compact-selection #bar{display:none!important}
        #bar{gap:3px!important;padding:4px!important;border:.65px solid var(--border)!important;border-radius:13px!important;backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);animation:plaude-lasso-in 200ms cubic-bezier(.22,.75,.25,1)}
        #bar button{border-radius:9px!important;padding:6px 11px!important;font-size:12px!important;font-weight:500!important;transition:background-color 140ms ease-out,color 140ms ease-out,transform 100ms cubic-bezier(.22,.75,.25,1),opacity 140ms ease-out}
        #bar button:active{transform:scale(.96)}
        #bar button[hidden]{display:none!important}
        #bar #send{background:#141413!important;color:#faf9f5!important}
        #bar #send:hover{background:#2a2927!important}
        :root[data-skin=codexDragon] #bar #send{background:#465af4!important;color:#ffffff!important}
        :root[data-skin=codexDragon] #bar #send:hover{background:#374ae0!important}
        :root[data-skin=antigravityCat] #bar #send{background:#7c3aed!important;color:#ffffff!important}
        :root[data-skin=antigravityCat] #bar #send:hover{background:#6d28d9!important}
        body.dark #bar #send{background:#f0efec!important;color:#141413!important}
        body.dark #bar #send:hover{background:#ffffff!important}
        :root[data-skin=codexDragon] body.dark #bar #send{background:#9ca6fc!important;color:#121528!important}
        :root[data-skin=codexDragon] body.dark #bar #send:hover{background:#b4bcff!important}
        :root[data-skin=antigravityCat] body.dark #bar #send{background:#c4b5fd!important;color:#18112b!important}
        :root[data-skin=antigravityCat] body.dark #bar #send:hover{background:#d8ccff!important}
        #hint{padding:5px 13px!important;border:.65px solid var(--border)!important;backdrop-filter:blur(12px);-webkit-backdrop-filter:blur(12px);font-size:11.5px!important;animation:plaude-lasso-in 200ms cubic-bezier(.22,.75,.25,1)}
        #error{border:.65px solid rgba(184,68,42,.28)!important;border-radius:10px!important;backdrop-filter:blur(12px);-webkit-backdrop-filter:blur(12px)}
        @keyframes plaude-lasso-in{from{opacity:0;transform:translateY(4px) scale(.97)}to{opacity:1;transform:none}}
        @keyframes plaude-lasso-frame{from{opacity:0}to{opacity:1}}
        @media(prefers-reduced-motion:reduce){.dim,#border,.handle,#bar,#bar button,#hint{animation:none!important;transition:none!important;transform:none!important}}
        """
        let cssLiteral = (try? String(data: JSONSerialization.data(withJSONObject: claudeLassoCSS, options: .fragmentsAllowed), encoding: .utf8)) ?? "\"\""
        content.addUserScript(WKUserScript(source:"(()=>{const style=document.createElement('style');style.textContent=\(cssLiteral);document.head.appendChild(style);window.__plaudeLassoAccent='#d97757';window.plaudeLassoSkin=(skin,accent)=>{document.documentElement.dataset.skin=skin||'plaude';window.__plaudeLassoAccent=accent||'#d97757'};const context=document.querySelector('canvas')?.getContext('2d');if(context){const descriptor=Object.getOwnPropertyDescriptor(CanvasRenderingContext2D.prototype,'strokeStyle');Object.defineProperty(context,'strokeStyle',{get(){return descriptor.get.call(this)},set(value){descriptor.set.call(this,value==='#3b82f6'?(window.__plaudeLassoAccent||'#d97757'):value)}})}})()",injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        web.loadFileURL(file,allowingReadAccessTo:folder)
    }
    func setSkin(_ next: ClawdProviderSkin) {
        skin = next
        guard ready else { return }
        let accent = next.accentHexLight
        web.evaluateJavaScript("window.plaudeLassoSkin?.('\(next.rawValue)','\(accent)')", completionHandler: nil)
    }
    func emit(_ event: String, _ payload: Any) {
        guard ready else {
            if event == "show" { pending.removeAll() }
            if pending.count < 4096 { pending.append((event,payload)) }; return
        }
        guard JSONSerialization.isValidJSONObject([event,payload]), let data = try? JSONSerialization.data(withJSONObject:[event,payload]), let json = String(data:data,encoding:.utf8) else { return }
        web.evaluateJavaScript("window.plaudeLassoEmit(...\(json))",completionHandler:nil)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        setSkin(skin)
        let values = pending; pending.removeAll()
        for (event,payload) in values { emit(event,payload) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url?.standardizedFileURL
        decisionHandler(navigationAction.targetFrame?.isMainFrame == true && url == file.standardizedFileURL ? .allow : .cancel)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.standardizedFileURL == file.standardizedFileURL,
              let body = message.body as? [String:Any], body["nonce"] as? String == nonce else { return }
        self.message?(body)
    }
}

@MainActor private final class WeakLassoHandler: NSObject, WKScriptMessageHandler {
    weak var owner: LassoPage?
    init(_ owner: LassoPage) { self.owner = owner }
    func userContentController(_ userContentController: WKUserContentController,didReceive message: WKScriptMessage) { owner?.userContentController(userContentController,didReceive:message) }
}
