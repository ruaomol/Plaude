import AppKit
import PiKit
@testable import Plaude

@main struct CallExpressionChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let raw="嗯。[EMO happy]这个确实。[EMO annoyed]算了。"
        let projection=CompanionExpressionProjection.parse(raw)
        precondition(projection.text == "嗯。这个确实。算了。")
        precondition(projection.cues.map(\.expression) == [.happy,.annoyed])
        for length in 0...raw.count {
            let partial=CompanionExpressionProjection.parse(String(raw.prefix(length)))
            precondition(!partial.text.contains("["),"An incomplete expression tag leaked into captions")
        }
        precondition(CompanionExpressionProjection.parse("[EMO unknown]嗯").text == "嗯")
        precondition(CompanionExpressionProjection.parse("[Example] 嗯").text == "[Example] 嗯")
        precondition(CompanionReplyProjection.text([.init(kind:.assistant,text:raw+"\n<call-state n=\"1\">continue</call-state>")]) == projection.text)
        var motion=ClawdCallExpression()
        motion.request(.happy,at:0);precondition(motion.current == .happy)
        motion.request(.angry,at:0.1);motion.request(.shy,at:0.2)
        motion.advance(at:1.19);precondition(motion.current == .happy)
        motion.advance(at:1.21);precondition(motion.current == .shy,"A burst did not coalesce to its last choice")
        motion.request(.shy,at:1.3);motion.advance(at:10);precondition(motion.current == .shy)

        // Compose every handmade face with the actual phone artwork. Body and
        // props remain byte-equivalent XML elements, not newly drawn variants.
        let original=try String(contentsOf:ClawdAssets.directory.appendingPathComponent("clawd-call-listening.svg"),encoding:.utf8)
        let sheet=NSImage(size:.init(width:1000,height:400))
        sheet.lockFocus();NSColor(calibratedWhite:0.985,alpha:1).setFill();NSRect(x:0,y:0,width:1000,height:400).fill()
        for (index,expression) in CompanionExpression.allCases.enumerated() {
            let face=expression.asset.map { ClawdAssets.directory.appendingPathComponent($0) }
            let composed=ClawdArtworkSource.withFace(original,face:face)
            let document=try XMLDocument(xmlString:composed)
            let baseline=try XMLDocument(xmlString:original)
            if face != nil {
                let resting=try document.nodes(forXPath:"//*[@class='face-rest']")
                let peak=try document.nodes(forXPath:"//*[@class='face-peak']").first!
                func rectCount(_ node:XMLNode)->Int { (node.name == "rect" ? 1:0)+(node.children ?? []).reduce(0) { $0+rectCount($1) } }
                precondition(resting.isEmpty,"Hidden holding eyes leaked into the static face")
                precondition(rectCount(peak) == 2,"A static face must contain exactly two eye bars")
            }
            for xpath in ["//*[@id='torso']","//*[@id='legs']","//*[@class='call-hand']"] {
                let actual=try document.nodes(forXPath:xpath).map(\.xmlString),expected=try baseline.nodes(forXPath:xpath).map(\.xmlString)
                precondition(actual == expected,"Face replacement altered the character's body or phone")
            }
            let crop=composed.replacingOccurrences(of:"viewBox=\"-15 -25 45 45\"",with:"viewBox=\"-4 1 26 17\"")
            let image=NSImage(data:Data(ClawdArtworkSource.withoutGroundPlane(crop).utf8))!
            let x=CGFloat(index%5)*200,y=CGFloat(1-index/5)*200
            image.draw(in:.init(x:x+16,y:y+48,width:168,height:110))
            (expression.rawValue as NSString).draw(at:.init(x:x+22,y:y+20),withAttributes:[.font:NSFont.systemFont(ofSize:13),.foregroundColor:NSColor.darkGray])
        }
        sheet.unlockFocus()
        let image=NSBitmapImageRep(data:sheet.tiffRepresentation!)!
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/call-expressions.png"))
        print("PASS: split/unknown tags, transcript hiding, audio-position cues, deduplicated transitions and ten composed phone expressions")
    }
}
