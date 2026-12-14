import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Native AppKit `NSTextView` composer supporting `⌘V` image/file paste, drag-and-drop file/image ingestion,
/// CJK IME marked-text composition, `Return` to submit, `Shift+Return` for newline, and smooth auto-sizing height.
struct PiriComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    let placeholder: String
    let isDark: Bool
    var focusTrigger: Int = 0
    var acceptsAttachments = true
    let onSubmit: () -> Void
    let onPasteAttachment: () -> Bool
    let onDropURLs: ([URL]) -> Void
    let onDropImage: (NSImage) -> Void

    static let minHeight: CGFloat = 24
    static let maxHeight: CGFloat = 104

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true

        let textView = PiriInputNSTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = true
        textView.font = CuetFont.nsSans(13.8, weight: .regular)
        textView.textContainerInset = NSSize(width: 0, height: 3)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.placeholderString = placeholder
        textView.acceptsAttachments = acceptsAttachments
        if !acceptsAttachments { textView.registerForDraggedTypes([.string]) }

        textView.onReturnSubmit = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSubmit()
        }
        textView.onPasteIntercept = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onPasteAttachment() ?? false
        }
        textView.onDropURLs = { [weak coordinator = context.coordinator] urls in
            coordinator?.parent.onDropURLs(urls)
        }
        textView.onDropImage = { [weak coordinator = context.coordinator] image in
            coordinator?.parent.onDropImage(image)
        }

        scroll.documentView = textView
        context.coordinator.textView = textView
        applyTheme(to: textView)
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }

        textView.placeholderString = placeholder
        applyTheme(to: textView)

        if !textView.hasMarkedText(), textView.string != text {
            textView.string = text
            textView.needsDisplay = true
        }
        context.coordinator.recalculateHeight()

        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async {
                if let win = textView.window, win.isVisible {
                    win.makeFirstResponder(textView)
                }
            }
        }
    }

    private func applyTheme(to textView: PiriInputNSTextView) {
        let primary = isDark
            ? NSColor(srgbRed: 0.980, green: 0.976, blue: 0.961, alpha: 1)
            : NSColor(srgbRed: 0.078, green: 0.078, blue: 0.075, alpha: 1)
        let placeholderColor = isDark
            ? NSColor(srgbRed: 0.612, green: 0.604, blue: 0.573, alpha: 0.78)
            : NSColor(srgbRed: 0.529, green: 0.525, blue: 0.498, alpha: 1)
        let caret = NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1)
        if textView.textColor != primary {
            textView.textColor = primary
            textView.insertionPointColor = caret
        }
        if textView.placeholderColor != placeholderColor {
            textView.placeholderColor = placeholderColor
            textView.needsDisplay = true
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PiriComposerTextView
        weak var textView: PiriInputNSTextView?
        var lastFocusTrigger = -1

        init(parent: PiriComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            textView.needsDisplay = true
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let textView,
                  let container = textView.textContainer,
                  let layoutManager = textView.layoutManager else { return }
            layoutManager.ensureLayout(for: container)
            let used = layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2
            let clamped = min(PiriComposerTextView.maxHeight, max(PiriComposerTextView.minHeight, ceil(used)))
            if abs(parent.measuredHeight - clamped) > 0.5 {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if abs(self.parent.measuredHeight - clamped) > 0.5 {
                        self.parent.measuredHeight = clamped
                    }
                }
            }
        }
    }
}

final class PiriInputNSTextView: NSTextView {
    var placeholderString: String = "" { didSet { if oldValue != placeholderString { needsDisplay = true } } }
    var placeholderColor: NSColor = .placeholderTextColor
    var onReturnSubmit: (() -> Void)?
    var onPasteIntercept: (() -> Bool)?
    var onDropURLs: (([URL]) -> Void)?
    var onDropImage: ((NSImage) -> Void)?
    var acceptsAttachments = true

    override func awakeFromNib() {
        super.awakeFromNib()
        registerDragTypes()
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        registerDragTypes()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerDragTypes()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerDragTypes()
    }

    private func registerDragTypes() {
        registerForDraggedTypes([.fileURL, .png, .tiff, .string])
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, !hasMarkedText(), !placeholderString.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 13.5),
                .foregroundColor: placeholderColor
            ]
            let inset = textContainerInset
            let rect = NSRect(x: inset.width + 1, y: inset.height, width: max(10, bounds.width - inset.width * 2 - 2), height: bounds.height)
            (placeholderString as NSString).draw(in: rect, withAttributes: attrs)
        }
    }

    override func paste(_ sender: Any?) {
        if onPasteIntercept?() == true {
            return
        }
        pasteAsPlainText(sender)
    }

    override func keyDown(with event: NSEvent) {
        // Return / Keypad Enter without Shift/Option/Control submits when IME composition is inactive.
        if (event.keyCode == 36 || event.keyCode == 76), !hasMarkedText() {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if !flags.contains(.shift), !flags.contains(.option), !flags.contains(.control) {
                onReturnSubmit?()
                return
            }
        }
        super.keyDown(with: event)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard acceptsAttachments else { return super.draggingEntered(sender) }
        let board = sender.draggingPasteboard
        if board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || NSImage.canInit(with: board) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard acceptsAttachments else { return super.performDragOperation(sender) }
        let board = sender.draggingPasteboard
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            onDropURLs?(urls)
            return true
        }
        if let image = NSImage(pasteboard: board) {
            onDropImage?(image)
            return true
        }
        return super.performDragOperation(sender)
    }
}
