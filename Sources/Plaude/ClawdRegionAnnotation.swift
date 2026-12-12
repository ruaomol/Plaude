import AppKit
import PointTakenInk
import PiKit

/// Ink stays in display point coordinates. Adjusting Orb's crop therefore never
/// stretches a mark or changes which screen pixel it identifies.
struct ClawdRegionInk {
    var strokes: [[CGPoint]] = []
    var width: CGFloat = 3
    var strokeColor: CGColor = CGColor(srgbRed: 217/255, green: 119/255, blue: 87/255, alpha: 1)

    static func path(_ points: [CGPoint], width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        if points.count == 1 {
            let radius = width * 4.5
            path.addEllipse(in:CGRect(x:first.x-radius,y:first.y-radius,width:radius*2,height:radius*2))
            return path
        }
        path.move(to:first)
        if points.count > 2 {
            for i in 1..<(points.count-1) {
                let next=points[i+1], point=points[i]
                path.addQuadCurve(to:CGPoint(x:(point.x+next.x)/2,y:(point.y+next.y)/2),control:point)
            }
        }
        path.addLine(to:points[points.count-1]);return path
    }
    func draw(in context:CGContext) {
        context.setLineCap(.round);context.setLineJoin(.round);context.setLineWidth(width)
        context.setStrokeColor(strokeColor)
        context.setShadow(offset:.zero,blur:width*0.4,color:CGColor(gray:0,alpha:0.45))
        for stroke in strokes { context.addPath(Self.path(stroke,width:width));context.strokePath() }
    }
    func render(_ image: CGImage, displaySize: CGSize, region: CGRect,
                pixelCrop: CGRect? = nil, dimOutside: Bool = false) throws -> CGImage {
        let fullPixels = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let crop = pixelCrop ?? fullPixels
        guard fullPixels.contains(crop), !crop.isEmpty,
              let source = crop == fullPixels ? image : image.cropping(to: crop) else {
            throw RPCError("截图失败，请重试")
        }
        guard !strokes.isEmpty || dimOutside else { return source }
        guard displaySize.width>0,displaySize.height>0,
              let context=CGContext(data:nil,width:source.width,height:source.height,bitsPerComponent:8,bytesPerRow:0,
                                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw RPCError("无法生成圈选画面，请重试") }
        let output = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let sx = CGFloat(image.width) / displaySize.width
        let sy = CGFloat(image.height) / displaySize.height
        context.draw(source, in: output)
        if dimOutside {
            let highlight = CGRect(x: region.minX * sx - crop.minX, y: output.height - (region.maxY * sy - crop.minY),
                                   width: region.width * sx, height: region.height * sy)
            context.addRect(output)
            context.addRect(highlight)
            context.setFillColor(CGColor(gray: 0, alpha: 0.45))
            context.drawPath(using: .eoFill)
        }
        if !strokes.isEmpty {
            context.translateBy(x: -crop.minX, y: output.height + crop.minY)
            context.scaleBy(x: sx, y: -sy)
            context.clip(to: region)
            draw(in: context)
        }
        guard let result=context.makeImage() else { throw RPCError("无法生成圈选画面，请重试") }
        return result
    }
}

/// A narrow native port around Point Taken's unmodified stroke/fit algorithms.
/// Only drawing inside the crop is intercepted; Orb keeps all four handles,
/// adjustment gestures, outside cancellation and confirmation actions.
@MainActor final class ClawdRegionAnnotation: NSView {
    override var isFlipped:Bool { true }
    override var acceptsFirstResponder:Bool { true }
    var onCancel:(()->Void)?
    var region:CGRect? { didSet { layoutToolbar();needsDisplay=true } }
    var skin: ClawdProviderSkin = .plaude {
        didSet {
            ink.strokeColor = skin.inkCGColor
            updateButtons()
            needsDisplay = true
        }
    }
    private(set) var annotating=false
    var editable=true { didSet { for button in buttons { button.isEnabled=editable };if !editable { finishStroke() };updateButtons() } }
    private(set) var ink=ClawdRegionInk()
    private var stroke:InkStroke?
    private var restTimer:Timer?
    private var selected:InkTool? = .free
    private let toolbar=NSVisualEffectView()
    private var buttons:[NSButton]=[]
    private weak var undoButton:NSButton?

    override init(frame:NSRect) {
        super.init(frame:frame)
        toolbar.material = .popover;toolbar.blendingMode = .withinWindow;toolbar.state = .active
        toolbar.wantsLayer=true;toolbar.layer?.cornerRadius=12;toolbar.layer?.borderWidth=0.65
        toolbar.layer?.borderColor=NSColor(Theme.border).withAlphaComponent(0.85).cgColor
        toolbar.layer?.backgroundColor=NSColor(Theme.canvas).withAlphaComponent(0.92).cgColor
        toolbar.isHidden=true;addSubview(toolbar)
        let definitions:[(String,String,Selector)] = [
            ("cursorarrow","调整选区",#selector(adjust)),("scribble","自由画笔",#selector(pen)),
            ("rectangle","矩形",#selector(box)),("oval","椭圆",#selector(ellipse)),
            ("arrow.uturn.backward","撤销",#selector(undoMark)),("xmark","完成标注",#selector(closeTools))]
        for (index,definition) in definitions.enumerated() {
            let button=NSButton(image:NSImage(systemSymbolName:definition.0,accessibilityDescription:InterfaceLanguage.text(definition.1))!,target:self,action:definition.2)
            button.bezelStyle = .recessed;button.isBordered=false;button.setButtonType(.toggle)
            button.wantsLayer=true;button.layer?.cornerRadius=8
            button.toolTip=InterfaceLanguage.text(definition.1);button.frame=CGRect(x:5+34*index,y:5,width:32,height:32)
            toolbar.addSubview(button);buttons.append(button)
        }
        undoButton=buttons[4];updateButtons()
    }
    required init?(coder:NSCoder) { nil }
    deinit { restTimer?.invalidate() }
    func reset() {
        finishStroke();ink=ClawdRegionInk(width:InkStyle.width(screenShortSide:min(bounds.width,bounds.height)),strokeColor:skin.inkCGColor)
        region=nil;annotating=false;toolbar.isHidden=true;toolbar.alphaValue=1;selected = .free;editable=true;updateButtons();needsDisplay=true
    }
    func showTools() {
        guard editable,region != nil else { return }
        annotating=true;selected = .free;layoutToolbar();updateButtons()
        if toolbar.isHidden {
            toolbar.isHidden=false
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                toolbar.alphaValue=0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration=0.16
                    ctx.timingFunction=CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.25, 1)
                    toolbar.animator().alphaValue=1
                }
            } else { toolbar.alphaValue=1 }
        }
        window?.makeFirstResponder(self);window?.invalidateCursorRects(for:self)
    }
    func end() { reset() }
    func snapshot() -> ClawdRegionInk { finishStroke();return ink }
    override func hitTest(_ point:NSPoint)->NSView? {
        let local=convert(point,from:superview)
        guard !isHidden else { return nil }
        if annotating,toolbar.frame.contains(local) { return super.hitTest(point) }
        guard editable,annotating,selected != nil,region?.insetBy(dx:8,dy:8).contains(local)==true else { return nil }
        return self
    }
    override func resetCursorRects() {
        if editable,annotating,selected != nil,let region { addCursorRect(region.insetBy(dx:8,dy:8),cursor:.crosshair) }
    }
    private func tool(_ event:NSEvent)->InkTool {
        let flags=event.modifierFlags
        if flags.contains(.shift) || flags.contains(.option) { return InkModifiers.snapTool(shift:flags.contains(.shift),option:flags.contains(.option)) }
        return selected ?? .free
    }
    override func mouseDown(with event:NSEvent) {
        guard editable,annotating,selected != nil,!event.modifierFlags.contains(.command),let region else { return }
        let point=convert(event.locationInWindow,from:nil)
        guard region.insetBy(dx:8,dy:8).contains(point) else { return }
        window?.makeFirstResponder(self);stroke=InkStroke(at:point,tool:tool(event));needsDisplay=true
        restTimer?.invalidate()
        let timer=Timer(timeInterval:1/30,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.stroke?.checkRest()==true { self?.needsDisplay=true } }
        }
        restTimer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    override func mouseDragged(with event:NSEvent) {
        guard editable,let stroke,let region else { return }
        let p=convert(event.locationInWindow,from:nil)
        let clamped=CGPoint(x:min(max(p.x,region.minX),region.maxX),y:min(max(p.y,region.minY),region.maxY))
        if stroke.move(to:clamped,tool:tool(event)) { needsDisplay=true }
    }
    override func flagsChanged(with event:NSEvent) { if stroke != nil { mouseDragged(with:event) } }
    override func mouseUp(with event:NSEvent) { mouseDragged(with:event);finishStroke() }
    override func keyDown(with event:NSEvent) {
        if event.keyCode==53 { onCancel?() }
        else if consumeUndo(event) { return }
        else { super.keyDown(with:event) }
    }
    func consumeUndo(_ event:NSEvent)->Bool {
        guard annotating,event.modifierFlags.intersection([.command,.shift,.control,.option]) == .command,
              event.charactersIgnoringModifiers?.lowercased()=="z" else { return false }
        undoMark();return true
    }
    override func performKeyEquivalent(with event:NSEvent)->Bool { consumeUndo(event) || super.performKeyEquivalent(with:event) }
    private func finishStroke() {
        restTimer?.invalidate();restTimer=nil
        if let stroke { ink.strokes.append(stroke.kept(minGap:1.5));self.stroke=nil;needsDisplay=true }
        updateButtons()
    }
    @objc func undoMark() { guard editable else { return };finishStroke();if !ink.strokes.isEmpty { ink.strokes.removeLast() };updateButtons();needsDisplay=true }
    @objc private func adjust() { select(nil) }
    @objc private func pen() { select(.free) }
    @objc private func box() { select(.box) }
    @objc private func ellipse() { select(.ellipse) }
    @objc private func closeTools() { finishStroke();annotating=false;toolbar.isHidden=true;window?.invalidateCursorRects(for:self) }
    private func select(_ tool:InkTool?) { finishStroke();selected=tool;updateButtons();window?.invalidateCursorRects(for:self) }
    private func updateButtons() {
        let activeFill = NSColor(skin.bubbleAccent).withAlphaComponent(skin == .plaude ? 0.12 : 0.14).cgColor
        for (index,button) in buttons.enumerated() {
            let active = index<4 && [nil,InkTool.free,.box,.ellipse][index]==selected
            button.state = active ? .on : .off
            button.contentTintColor = active ? NSColor(skin.bubbleAccent) : NSColor(Theme.secondary)
            button.layer?.backgroundColor = active ? activeFill : NSColor.clear.cgColor
        }
        undoButton?.isEnabled=editable && (!ink.strokes.isEmpty || stroke != nil)
    }
    private func layoutToolbar() {
        guard let region else { return }
        let width:CGFloat=216,height:CGFloat=42
        // Opposite Orb's confirmation bar (normally below, above at the bottom).
        let confirmationFitsBelow=region.maxY+8+44 <= bounds.height-8
        let y=confirmationFitsBelow && region.minY-height-8 >= 8 ? region.minY-height-8 : min(bounds.height-height-8,region.minY+8)
        toolbar.frame=CGRect(x:min(max(8,region.minX),max(8,bounds.width-width-8)),y:max(8,y),width:width,height:height)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let region,let context=NSGraphicsContext.current?.cgContext else { return }
        context.saveGState();defer { context.restoreGState() };context.clip(to:region)
        var visible=ink;if let stroke { visible.strokes.append(stroke.display) };visible.draw(in:context)
    }
}
