import AppKit

/// Text and placeholder share the native editor's storage, including IME marked
/// text. A delayed SwiftUI binding can no longer draw a second text layer.
class ComposerTextView: NSTextView {
    private var nativeFileDrag = false
    var pixelRendering=false
    var submit: (() -> Void)?
    var queue: (() -> Void)?
    var commandKey: ((UInt16) -> Bool)?
    var pasteAttachments:((NSPasteboard)->Bool)?
    var onFocusChange: ((Bool) -> Void)?
    var compositionWillChange: ((ComposerTextView, NSRange) -> Void)?
    var compositionDidChange: ((ComposerTextView) -> Void)?
    private(set) var textInputDepth = 0
    var placeholder = "" { didSet { if oldValue != placeholder { needsDisplay = true } } }
    var placeholderColor: NSColor = .placeholderTextColor
    var showsPlaceholder: Bool { string.isEmpty && !hasMarkedText() }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChange?(true) }; return accepted
    }
    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onFocusChange?(false) }; return accepted
    }
    @discardableResult func applyModelText(_ value: String, caret: Int? = nil) -> Bool {
        guard !hasMarkedText(), string != value else { return false }
        string = value
        let length = value.utf16.count
        setSelectedRange(NSRange(location: min(length, max(0, caret ?? length)), length: 0))
        needsDisplay = true
        return true
    }
    override func draw(_ dirtyRect: NSRect) {
        if pixelRendering { NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current?.shouldAntialias=false }
        defer { if pixelRendering { NSGraphicsContext.restoreGraphicsState() } }
        super.draw(dirtyRect)
        guard showsPlaceholder else { return }
        let origin = textContainerOrigin
        let padding = textContainer?.lineFragmentPadding ?? 0
        let rect = NSRect(x: origin.x + padding, y: origin.y,
                          width: max(0, bounds.width - origin.x - padding * 2), height: max(0, bounds.height - origin.y))
        (placeholder as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
                                     attributes: [.font: font ?? NSFont.systemFont(ofSize: 15), .foregroundColor: placeholderColor])
    }
    override func didChangeText() { super.didChangeText(); needsDisplay = true }
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        textInputDepth += 1
        let range = replacementRange.location != NSNotFound ? replacementRange : hasMarkedText() ? markedRange() : self.selectedRange()
        compositionWillChange?(self, range)
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        textInputDepth -= 1
        compositionDidChange?(self)
        needsDisplay = true
    }
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        textInputDepth += 1
        super.insertText(insertString, replacementRange: replacementRange)
        textInputDepth -= 1
        compositionDidChange?(self)
    }
    override func unmarkText() {
        textInputDepth += 1
        super.unmarkText()
        textInputDepth -= 1
        compositionDidChange?(self)
        needsDisplay = true
    }
    override func paste(_ sender:Any?) {
        if isEditable,pasteAttachments?(.general) == true { return }
        super.paste(sender)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let destination = WindowFileDropDestination.destination(for: window), !WindowFileDropDestination.fileURLs(sender.draggingPasteboard).isEmpty else { return super.draggingEntered(sender) }
        nativeFileDrag = true
        return destination.enter(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if nativeFileDrag { return WindowFileDropDestination.destination(for: window)?.enter(sender) ?? [] }
        return super.draggingUpdated(sender)
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if nativeFileDrag { return WindowFileDropDestination.destination(for: window)?.enter(sender) == .copy }
        return super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if nativeFileDrag { nativeFileDrag = false; return WindowFileDropDestination.destination(for: window)?.perform(sender) ?? false }
        return super.performDragOperation(sender)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        if nativeFileDrag { WindowFileDropDestination.destination(for: window)?.end(); nativeFileDrag = false }
        super.draggingExited(sender)
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        WindowFileDropDestination.destination(for: window)?.end(); nativeFileDrag = false
        super.concludeDragOperation(sender)
    }
    override func validateUserInterfaceItem(_ item:NSValidatedUserInterfaceItem)->Bool {
        if item.action == #selector(paste(_:)),isEditable,pasteAttachments != nil,
           NSPasteboard.general.availableType(from:[.fileURL,.png,.tiff]) != nil { return true }
        return super.validateUserInterfaceItem(item)
    }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
           commandKey?(event.keyCode) == true { return }
        if (event.keyCode == 36 || event.keyCode == 76), !event.modifierFlags.contains(.shift), !hasMarkedText() {
            if event.modifierFlags.contains(.command), let queue { queue(); return }
            if let submit { submit(); return }
        }
        super.keyDown(with: event)
    }
}
