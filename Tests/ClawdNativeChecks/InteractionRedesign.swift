import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct InteractionRedesignChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            let output=URL(fileURLWithPath:"Artifacts/companion-choice-deck")
            try! FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
            let owner=ClawdDesktopPanel(contentRect:CGRect(x:400,y:70,width:120,height:120),styleMask:[.borderless],backing:.buffered,defer:false)
            owner.isReleasedWhenClosed=false;owner.backgroundColor = .clear;owner.isOpaque=false;owner.orderFrontRegardless()
            let bubble=ClawdBubbleWindow(),screen=NSScreen.main!.visibleFrame
            let torso=CGRect(x:440,y:80.6667,width:40,height:26.6667)
            var answers:[JSON?]=[],indices:[Int?]=[]
            bubble.model.answer={ _,index,value in indices.append(index);answers.append(value) }
            @MainActor func wait() async { try! await Task.sleep(for:.milliseconds(180)) }
            @MainActor func capture(_ name:String) {
                let view=bubble.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
                if name == "single-selected" || name == "multi-with-input" || name == "short-choices" {
                    let crop=CGRect(x:bubble.frame.minX-18,y:torso.minY-12,width:bubble.frame.width+36,height:bubble.frame.maxY-torso.minY+26)
                    let preview=NSImage(size:crop.size);preview.lockFocus()
                    NSColor(ClawdChrome.face).setFill();CGRect(origin:.zero,size:crop.size).fill()
                    ClawdArtworkSource.image("clawd-idle-follow.svg")?.draw(in:owner.frame.offsetBy(dx:-crop.minX,dy:-crop.minY))
                    NSImage(cgImage:bitmap.cgImage!,size:view.bounds.size).draw(in:bubble.frame.offsetBy(dx:-crop.minX,dy:-crop.minY))
                    preview.unlockFocus()
                    try! NSBitmapImageRep(data:preview.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+"-with-pet.png"))
                }
            }
            @MainActor func value(_ n:NSObject,_ key:String)->Any? { n.responds(to:NSSelectorFromString(key)) ? n.value(forKey:key):nil }
            @MainActor func nodes(_ object:Any)->[NSObject] {
                guard let n=object as? NSObject else { return [] }
                return [n]+(((value(n,"accessibilityChildren") ?? n.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap { nodes($0) }
            }
            @MainActor func press(_ id:String) {
                guard let n=nodes(bubble.contentView!).first(where:{value($0,"accessibilityIdentifier") as? String == id}) else {
                    let dump=nodes(bubble.contentView!).map { "\(type(of:$0)) \(value($0,"accessibilityIdentifier") ?? "-") \(value($0,"accessibilityLabel") ?? "-")" }.joined(separator:"\n")
                    try! dump.write(to:output.appendingPathComponent("ax.txt"),atomically:true,encoding:.utf8);fatalError("Missing accessible control: "+id)
                }
                precondition((n as AnyObject).accessibilityPerformPress?() == true,"AX press failed: "+id)
            }
            @MainActor func findEditor(_ view:NSView)->ComposerTextView? {
                (view as? ComposerTextView) ?? view.subviews.lazy.compactMap { findEditor($0) }.first
            }
            let choices=["先完整检查现有代码和测试，保留已经配置好的网页搜索、抓取工具，以及之后按需安装的原生兼容技能。","先查看单选、多选、输入和权限确认的真实界面效果，然后再统一调整字体、颜色与间距。","Use the existing Pi tool registry, preserve Unicode 👩🏽‍💻 and let this long option wrap naturally without a moving hover label."]
            var card=ClawdBubbleContent(id:"single",kind:.decision,text:"接下来想先从哪一步开始？",choices:choices,ownAnswer:true)
            bubble.present(card,revealed:card.text,near:torso,screen:screen,owner:owner,reduced:true)
            await wait();capture("single-light")
            precondition(bubble.frame.width>=280 && bubble.frame.height>250 && screen.contains(bubble.frame))
            press("clawd.question.option.0");await wait()
            precondition(answers.isEmpty,"Selecting a single choice sent an accidental answer")
            let stableHeight=bubble.frame.height
            capture("single-selected")
            press("clawd.question.option.1");await wait()
            for _ in 0..<40 {
                if nodes(bubble.contentView!).contains(where:{ value($0,"accessibilityIdentifier") as? String == "clawd.question.preview" && value($0,"accessibilityValue") as? String == choices[1] }) { break }
                try! await Task.sleep(for:.milliseconds(20))
            }
            let preview=nodes(bubble.contentView!).first { value($0,"accessibilityIdentifier") as? String == "clawd.question.preview" }!
            capture("single-alternative")
            let previewDump=nodes(preview).map { "\(type(of:$0)) | \(value($0,"accessibilityIdentifier") ?? "-") | \(value($0,"accessibilityValue") ?? "-")" }.joined(separator:"\n")
            if !previewDump.contains(choices[1]) {
                let dump=nodes(bubble.contentView!).map { "\(type(of:$0)) | \(value($0,"accessibilityIdentifier") ?? "-") | \(value($0,"accessibilityRole") ?? "-") | \(value($0,"accessibilityLabel") ?? "-") | \(value($0,"accessibilityValue") ?? "-")" }.joined(separator:"\n")
                try! dump.write(to:output.appendingPathComponent("failed-ax.txt"),atomically:true,encoding:.utf8)
            }
            try! previewDump.write(to:output.appendingPathComponent("preview-ax.txt"),atomically:true,encoding:.utf8)
            precondition(previewDump.contains(choices[1]),"Candidate changed without updating its complete readable answer")
            precondition(abs(bubble.frame.height-stableHeight)<1,"Browsing candidates changed the bubble height")
            press("clawd.question.selected.1");await wait()
            let disabled=nodes(bubble.contentView!).first { value($0,"accessibilityIdentifier") as? String == "clawd.question.submit" }!
            precondition(value(disabled,"isAccessibilityEnabled") as? Bool == false,"Removing the only answer left submit enabled")
            press("clawd.question.option.0");await wait();press("clawd.question.submit");await wait()
            precondition(answers.count==1 && answers.last! == .string(choices[0]))
            card.id="multi";card.multiple=true
            bubble.present(card,revealed:card.text,near:torso,screen:screen,owner:owner,reduced:true);await wait()
            press("clawd.question.option.0");press("clawd.question.option.2");await wait()
            bubble.makeKeyAndOrderFront(nil)
            press("clawd.question.other");await wait()
            let editor=findEditor(bubble.contentView!)!
            precondition(bubble.firstResponder === editor,"Writing your own answer did not focus its real editor")
            editor.string="保留原始资料与引用。";NotificationCenter.default.post(name:NSText.didChangeNotification,object:editor);await wait()
            press("clawd.question.option.1");await wait()
            press("clawd.question.selected.1");await wait()
            press("clawd.question.other");await wait()
            precondition(findEditor(bubble.contentView!)!.string=="保留原始资料与引用。","Browsing a candidate discarded the supplementary answer")
            capture("multi-with-input");press("clawd.question.submit");await wait()
            precondition(answers.last! == .array([.string(choices[0]),.string(choices[2]),.string("保留原始资料与引用。")]),"Multi-choice/custom text lost order or values")
            card.id="input";card.choices=[];card.multiple=false;card.text="还有什么需要补充的？"
            bubble.present(card,revealed:card.text,near:torso,screen:screen,owner:owner,reduced:true);await wait()
            let free=findEditor(bubble.contentView!)!;free.string="中文输入法、换行\n和长回答都需要保留。";NotificationCenter.default.post(name:NSText.didChangeNotification,object:free);await wait()
            capture("input-light");press("clawd.question.submit");await wait()
            precondition(answers.last! == .string(free.string))
            card.id="long";card.choices=(0..<14).map { "\($0+1). "+choices[$0%choices.count] };card.text=String(repeating:"长问题仍应完整呈现。",count:12)
            bubble.present(card,revealed:card.text,near:torso,screen:screen,owner:owner,reduced:true);await wait();capture("long-scroll")
            let submit=nodes(bubble.contentView!).first { value($0,"accessibilityIdentifier") as? String == "clawd.question.submit" }!
            precondition(bubble.frame.intersects((value(submit,"accessibilityFrame") as! NSValue).rectValue),"Fixed footer escaped viewport")
            bubble.appearance=NSAppearance(named:.darkAqua);await wait();capture("long-dark")
            for width:CGFloat in [28,40,64] {
                bubble.anchor(to:CGRect(x:screen.maxX-38,y:screen.maxY-100,width:28,height:22),screen:screen,owner:owner,reduced:true,bodyWidth:width)
                await wait();precondition(screen.contains(bubble.frame));capture("edge-\(Int(width))")
            }
            bubble.appearance=NSAppearance(named:.aqua)
            card.id="short";card.text="这份内容主要给谁看？";card.choices=["团队内部","客户或外部方","两者都需要"]
            bubble.present(card,revealed:card.text,near:torso,screen:screen,owner:owner,reduced:true);await wait()
            press("clawd.question.option.1");await wait();capture("short-choices")
            let shortHeight=bubble.frame.height
            precondition(!nodes(bubble.contentView!).contains { value($0,"accessibilityIdentifier") as? String == "clawd.question.preview" },"Short complete labels were repeated in a redundant reading area")
            press("clawd.question.other");await wait()
            precondition(bubble.frame.height>shortHeight+50 && findEditor(bubble.contentView!) != nil,"Writing did not expand the same compact bubble")
            press("clawd.question.option.1");await wait()
            precondition(abs(bubble.frame.height-shortHeight)<1,"Returning to a short answer retained a blank editor area")
            card.id="refined-single";card.text="你更喜欢哪种问题形式？";card.multiple=false
            card.choices=["单选 (Recommended)","多选","开放填写","都可以"]
            bubble.present(card,revealed:card.text,near:torso,screen:screen,owner:owner,reduced:true);await wait()
            press("clawd.question.option.1");await wait();capture("single-refined")
            let iconSubmit=nodes(bubble.contentView!).first { value($0,"accessibilityIdentifier") as? String == "clawd.question.submit" }!
            let submitFrame=(value(iconSubmit,"accessibilityFrame") as! NSValue).rectValue
            precondition(submitFrame.width<=26 && value(iconSubmit,"accessibilityLabel") as? String == "提交回答","Submit became a text button again")
            card.id="refined-multi";card.multiple=true
            bubble.present(card,revealed:card.text,near:torso,screen:screen,owner:owner,reduced:true);await wait()
            press("clawd.question.option.0");press("clawd.question.option.2");await wait();capture("multi-refined")
            let request=PermissionRequest(rpcID:.number(81),params:.object(["options":.array([.object(["optionId":.string("opaque-allow"),"kind":.string("allow_once")]),.object(["optionId":.string("opaque-deny"),"kind":.string("reject_once")])])]))
            let permission=ClawdBubbleContent(id:"permission",kind:.decision,text:"允许执行这次命令吗？",detail:"git status --short",choices:["允许这一次","拒绝"],permission:request)
            bubble.present(permission,revealed:permission.text,near:torso,screen:screen,owner:owner,reduced:true);await wait()
            press("clawd.question.option.1");await wait();press("clawd.question.submit");await wait()
            precondition(indices.last! == 1 && answers.last! == nil,"Permission options lost their original action index")
            bubble.hide();owner.orderOut(nil)
            print("PASS: native candidate tabs, full answer preview, stable reading area, removable answer dock, exact single/multi submissions, custom draft retained while browsing, Unicode input, long decks, dark/light and display edges")
            app.terminate(nil)
        };app.run()
    }
}
