import AppKit
import PDFKit
import QuickLookUI
import SwiftUI
import VisionKit

@MainActor
struct PiriAttachmentMediaPreview: View {
    let url: URL
    let kind: PiriChatAttachment.Kind
    let image: NSImage?
    let isDark: Bool
    let frostLevel: CGFloat
    @Binding var imageSelection: PiriAttachmentImageRegion?
    let captureSelection: (String) -> Void

    init(url: URL, kind: PiriChatAttachment.Kind, image: NSImage?,
         isDark: Bool = true, frostLevel: CGFloat = 1,
         imageSelection: Binding<PiriAttachmentImageRegion?> = .constant(nil),
         captureSelection: @escaping (String) -> Void) {
        self.url = url
        self.kind = kind
        self.image = image
        self.isDark = isDark
        self.frostLevel = frostLevel
        _imageSelection = imageSelection
        self.captureSelection = captureSelection
    }

    static func containsImageSelection(at point: CGPoint, in view: NSView) -> Bool {
        if let canvas = view as? PiriAttachmentImageCanvas.Canvas {
            return canvas.containsSelectedPoint(at: point)
        }
        return view.subviews.contains { containsImageSelection(at: point, in: $0) }
    }

    var body: some View {
        Group {
            if PiriReplyFile.isLocalFileURL(url), FileManager.default.isReadableFile(atPath: url.path) {
                switch kind {
                case .image:
                    PiriAttachmentImageSource(
                        url: url,
                        image: image,
                        isDark: isDark,
                        frostLevel: frostLevel,
                        imageSelection: $imageSelection,
                        captureSelection: captureSelection
                    ).id(url)
                case .pdf:
                    PiriAttachmentPDFPreview(url: url, captureSelection: captureSelection)
                case .code, .document:
                    PiriAttachmentQuickLook(url: url)
                }
            } else {
                Label("无法预览此附件", systemImage: "doc.questionmark")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct PiriAttachmentImageSource: View {
    let url: URL
    let image: NSImage?
    let isDark: Bool
    let frostLevel: CGFloat
    @Binding var imageSelection: PiriAttachmentImageRegion?
    let captureSelection: (String) -> Void
    @ViewState private var fileImage: NSImage? = nil
    @ViewState private var loadedFile = false

    var body: some View {
        let suppliedImage = usable(image)
        Group {
            if let preview = suppliedImage ?? usable(fileImage) {
                PiriAttachmentImagePreview(
                    image: preview,
                    isDark: isDark,
                    frostLevel: frostLevel,
                    imageSelection: $imageSelection,
                    captureSelection: captureSelection
                )
            } else if loadedFile {
                PiriAttachmentQuickLook(url: url)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("正在加载图片")
            }
        }
        .task {
            guard suppliedImage == nil, !loadedFile else { return }
            fileImage = NSImage(contentsOf: url)
            loadedFile = true
        }
    }

    private func usable(_ image: NSImage?) -> NSImage? {
        guard let image, image.size.width.isFinite, image.size.height.isFinite,
              image.size.width > 0, image.size.height > 0 else { return nil }
        return image
    }
}

private struct PiriAttachmentImagePreview: View {
    let image: NSImage
    let isDark: Bool
    let frostLevel: CGFloat
    @Binding var imageSelection: PiriAttachmentImageRegion?
    let captureSelection: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.piriReplySoundCue) private var playSoundCue
    @ViewState private var zoom = PiriAttachmentImageMetrics()
    @ViewState private var command: PiriAttachmentImageZoom? = nil
    @ViewState private var selectsText = false
    @ViewState private var hoveredControl: String? = nil

    var body: some View {
        ZStack(alignment: .bottom) {
            PiriAttachmentImageCanvas(
                image: image,
                zoom: command,
                selectsText: selectsText,
                imageSelection: $imageSelection,
                viewportChanged: { zoom = $0 },
                captureSelection: captureSelection
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { imageSelection = nil }
                    .accessibilityHidden(true)
            }

            controls
                .padding(.bottom, 12)
        }
    }

    private var controls: some View {
        let percentage = Double(zoom.scale).formatted(.percent.precision(.fractionLength(0)))
        let isActualSize = abs(zoom.scale - 1.0) < 0.01

        return HStack(spacing: 3) {
            hudIconButton(
                id: "zoomOut",
                symbol: "minus",
                title: "缩小",
                disabled: zoom.scale <= zoom.minimum + 0.001
            ) {
                playSoundCue(.settingTick, 0.50)
                command = .init(.relative(0.8))
            }

            Button {
                playSoundCue(.settingTick, 0.52)
                command = .init(isActualSize ? .fit : .actualSize)
            } label: {
                Text(verbatim: percentage)
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(hoveredControl == "percent" ? .primary : .secondary)
                    .frame(minWidth: 42, minHeight: 24)
                    .padding(.horizontal, 4)
                    .background(
                        .primary.opacity(hoveredControl == "percent" ? (isDark ? 0.13 : 0.085) : 0),
                        in: Capsule(style: .continuous)
                    )
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.92))
            .onHover { updateHover($0, id: "percent") }
            .help(isActualSize ? "适合窗口" : "实际大小 (100%)")
            .accessibilityLabel("当前缩放 \(percentage)")

            hudIconButton(
                id: "zoomIn",
                symbol: "plus",
                title: "放大",
                disabled: zoom.scale >= PiriAttachmentImageGeometry.maximumScale - 0.001
            ) {
                playSoundCue(.settingTick, 0.50)
                command = .init(.relative(1.25))
            }

            Rectangle()
                .fill(.primary.opacity(isDark ? 0.14 : 0.11))
                .frame(width: 0.5, height: 13)
                .padding(.horizontal, 2)
                .accessibilityHidden(true)

            hudIconButton(
                id: "fit",
                symbol: "arrow.up.left.and.arrow.down.right",
                title: "适合窗口",
                disabled: zoom.fitting
            ) {
                playSoundCue(.settingTick, 0.52)
                command = .init(.fit)
            }

            if zoom.hasText {
                Rectangle()
                    .fill(.primary.opacity(isDark ? 0.14 : 0.11))
                    .frame(width: 0.5, height: 13)
                    .padding(.horizontal, 2)
                    .accessibilityHidden(true)

                hudIconButton(
                    id: "liveText",
                    symbol: selectsText ? "hand.draw" : "text.viewfinder",
                    title: selectsText ? "切换为拖动图片" : "选择图片文字",
                    active: selectsText
                ) {
                    playSoundCue(.modeSwitch, 0.52)
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.80)) {
                        selectsText.toggle()
                    }
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background {
            Color.clear
                .piriPaper(in: Capsule(style: .continuous))
                
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(.primary.opacity(isDark ? 0.16 : 0.10), lineWidth: 0.55)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: zoom.hasText)
    }

    private func hudIconButton(
        id: String,
        symbol: String,
        title: String,
        active: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredControl == id && !disabled
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .foregroundStyle(
                    disabled
                        ? Color.secondary.opacity(0.40)
                        : (active ? Color.assistantClay : (hovered ? Color.primary : Color.secondary))
                )
                .frame(width: 26, height: 24)
                .background(
                    active
                        ? Color.assistantClay.opacity(isDark ? 0.20 : 0.14)
                        : Color.primary.opacity(hovered ? (isDark ? 0.13 : 0.085) : 0),
                    in: Capsule(style: .continuous)
                )
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.88))
        .disabled(disabled)
        .onHover { updateHover($0, id: id) }
        .help(title)
        .accessibilityLabel(title)
    }

    private func updateHover(_ over: Bool, id: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.13)) {
            hoveredControl = over ? id : (hoveredControl == id ? nil : hoveredControl)
        }
    }
}

private struct PiriAttachmentImageMetrics: Equatable {
    var scale: CGFloat = 1
    var minimum: CGFloat = 0.125
    var fitting = true
    var hasText = false
}

private struct PiriAttachmentImageZoom {
    enum Action { case fit, actualSize, relative(CGFloat) }

    let id = UUID()
    let action: Action

    init(_ action: Action) { self.action = action }
}

private enum PiriAttachmentImageGeometry {
    static let maximumScale: CGFloat = 8

    static func fit(image: CGSize, viewport: CGSize) -> CGFloat? {
        guard image.width > 0, image.height > 0, viewport.width > 0, viewport.height > 0 else { return nil }
        return min(1, viewport.width / image.width, viewport.height / image.height)
    }

    static func constrain(_ viewport: CGRect, to document: CGRect) -> CGRect {
        func origin(_ proposed: CGFloat, start: CGFloat, length: CGFloat, visible: CGFloat) -> CGFloat {
            let end = start + length - visible
            if end < start { return (start + end) / 2 }
            return min(max(proposed, start), end)
        }
        return CGRect(
            x: origin(viewport.minX, start: document.minX, length: document.width, visible: viewport.width),
            y: origin(viewport.minY, start: document.minY, length: document.height, visible: viewport.height),
            width: viewport.width, height: viewport.height
        )
    }

    static func drag(from origin: CGPoint, by delta: CGSize, scale: CGFloat, flipped: Bool) -> CGPoint {
        CGPoint(x: origin.x - delta.width / scale,
                y: origin.y + (flipped ? delta.height : -delta.height) / scale)
    }

    static func normalizedPoint(_ point: CGPoint, in image: CGRect, flipped: Bool) -> CGPoint {
        let x = (point.x - image.minX) / image.width
        let y = (point.y - image.minY) / image.height
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, flipped ? y : 1 - y)))
    }

    static func drawingPoint(_ point: CGPoint, in bounds: CGRect, flipped: Bool) -> CGPoint {
        CGPoint(x: bounds.minX + point.x * bounds.width,
                y: bounds.minY + (flipped ? point.y : 1 - point.y) * bounds.height)
    }
}

private struct PiriAttachmentImageCanvas: NSViewRepresentable {
    let image: NSImage
    let zoom: PiriAttachmentImageZoom?
    let selectsText: Bool
    @Binding var imageSelection: PiriAttachmentImageRegion?
    let viewportChanged: (PiriAttachmentImageMetrics) -> Void
    let captureSelection: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Canvas {
        let canvas = Canvas()
        let coordinator = context.coordinator
        canvas.onViewportChanged = { [weak coordinator] in coordinator?.publishViewport($0) }
        if ImageAnalyzer.isSupported { coordinator.attach(to: canvas) }
        canvas.installSelectionOverlay()
        return canvas
    }

    func updateNSView(_ canvas: Canvas, context: Context) {
        let coordinator = context.coordinator
        coordinator.onViewportChanged = viewportChanged
        coordinator.captureSelection = captureSelection
        let selection = $imageSelection
        canvas.onSelection = { [weak coordinator] region in
            if region != nil { coordinator?.clearTextSelection() }
            selection.wrappedValue = region
        }
        if canvas.imageView.image !== image {
            canvas.display(image)
            coordinator.analyze(image)
        }
        canvas.syncSelection(imageSelection)
        coordinator.setTextMode(selectsText)
        if let zoom, zoom.id != coordinator.lastZoom {
            coordinator.lastZoom = zoom.id
            canvas.apply(zoom.action)
        }
    }

    static func dismantleNSView(_ canvas: Canvas, coordinator: Coordinator) {
        coordinator.cancel()
    }

    final class Canvas: NSScrollView, NSGestureRecognizerDelegate {
        let imageView: NSImageView = PreviewImageView(frame: .zero)
        private let viewport = PanClipView(frame: .zero)
        private let selectionOverlay = RegionOverlay(frame: .zero)
        private var selectionInProgress: [CGPoint] = []
        private var committedSelection: PiriAttachmentImageRegion?
        private lazy var regionGesture: NSPanGestureRecognizer = {
            let gesture = NSPanGestureRecognizer(target: self, action: #selector(selectRegion(_:)))
            gesture.buttonMask = 0x2
            gesture.delaysPrimaryMouseButtonEvents = false
            // A short secondary click fails recognition and stays on AppKit's normal context-menu path.
            gesture.delaysSecondaryMouseButtonEvents = true
            gesture.delegate = self
            return gesture
        }()
        private lazy var clearSelectionGesture: NSClickGestureRecognizer = {
            let gesture = NSClickGestureRecognizer(target: self, action: #selector(clearSelection(_:)))
            gesture.delaysPrimaryMouseButtonEvents = false
            gesture.delegate = self
            return gesture
        }()
        private(set) var fitting = true

        var onViewportChanged: ((PiriAttachmentImageMetrics) -> Void)?
        var onSelection: ((PiriAttachmentImageRegion?) -> Void)?
        var hasText = false { didSet { publishViewport() } }
        var selectsText = false {
            didSet { if oldValue != selectsText { window?.invalidateCursorRects(for: viewport) } }
        }
        var canPan: Bool {
            imageView.frame.width > viewport.bounds.width + 0.5 || imageView.frame.height > viewport.bounds.height + 0.5
        }

        init() {
            super.init(frame: .zero)
            contentView = viewport
            viewport.canvas = self
            viewport.drawsBackground = false
            drawsBackground = false
            borderType = .noBorder
            scrollerStyle = .overlay
            hasHorizontalScroller = true
            hasVerticalScroller = true
            autohidesScrollers = true
            allowsMagnification = true
            minMagnification = 0.01
            maxMagnification = PiriAttachmentImageGeometry.maximumScale
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.setAccessibilityLabel("附件图片")
            imageView.setAccessibilityHelp("按住右键沿图片区域画一圈")
            documentView = imageView
            viewport.addGestureRecognizer(regionGesture)
            viewport.addGestureRecognizer(clearSelectionGesture)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Use init()") }

        func installSelectionOverlay() {
            selectionOverlay.wantsLayer = true
            selectionOverlay.layerContentsRedrawPolicy = .onSetNeedsDisplay
            selectionOverlay.frame = imageView.bounds
            selectionOverlay.autoresizingMask = [.width, .height]
            imageView.addSubview(selectionOverlay, positioned: .above, relativeTo: nil)
        }

        func display(_ image: NSImage) {
            imageView.image = image
            imageView.frame = CGRect(origin: .zero, size: image.size)
            selectionInProgress = []
            committedSelection = nil
            updateSelectionOverlay()
            fitting = true
            needsLayout = true
        }

        func syncSelection(_ selection: PiriAttachmentImageRegion?) {
            guard selection != committedSelection else { return }
            selectionInProgress = []
            committedSelection = selection
            updateSelectionOverlay()
        }

        func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
            guard let window, event.window === window else { return false }
            if gestureRecognizer === clearSelectionGesture {
                return event.type == .leftMouseDown && isOutsideSelection(event.locationInWindow)
            }
            return gestureRecognizer === regionGesture && event.type == .rightMouseDown
                && beginSelection(at: event.locationInWindow)
        }

        func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: NSGestureRecognizer) -> Bool {
            gestureRecognizer === clearSelectionGesture
        }

        private func isOutsideSelection(_ locationInWindow: CGPoint) -> Bool {
            guard committedSelection != nil,
                  viewport.bounds.contains(viewport.convert(locationInWindow, from: nil)) else { return false }
            return !containsSelectedPoint(at: locationInWindow)
        }

        func containsSelectedPoint(at locationInWindow: CGPoint) -> Bool {
            guard let committedSelection,
                  viewport.bounds.contains(viewport.convert(locationInWindow, from: nil)) else { return false }
            let point = imageView.convert(locationInWindow, from: nil)
            return imageView.bounds.contains(point) && committedSelection.contains(normalizedImagePoint(point))
        }

        @objc private func clearSelection(_ gesture: NSClickGestureRecognizer) {
            guard gesture.state == .ended, isOutsideSelection(gesture.location(in: nil)) else { return }
            syncSelection(nil)
            onSelection?(nil)
        }

        private func beginSelection(at locationInWindow: CGPoint) -> Bool {
            selectionInProgress = []
            updateSelectionOverlay()
            let point = imageView.convert(locationInWindow, from: nil)
            guard viewport.bounds.contains(viewport.convert(locationInWindow, from: nil)),
                  imageView.bounds.contains(point) else { return false }
            selectionInProgress = [normalizedImagePoint(point)]
            return true
        }

        @objc private func selectRegion(_ gesture: NSPanGestureRecognizer) {
            switch gesture.state {
            case .began, .changed:
                appendSelectionPoint(gesture.location(in: imageView))
                updateSelectionOverlay()
            case .ended:
                appendSelectionPoint(gesture.location(in: imageView), minimumSpacing: 0)
                let selection = PiriAttachmentImageRegion(normalizedOutline: selectionInProgress)
                selectionInProgress = []
                if let selection {
                    committedSelection = selection
                    onSelection?(selection)
                }
                updateSelectionOverlay()
            case .cancelled, .failed:
                selectionInProgress = []
                updateSelectionOverlay()
            default:
                break
            }
        }

        private func appendSelectionPoint(_ imagePoint: CGPoint, minimumSpacing: CGFloat = 1.5) {
            let bounds = imageView.bounds
            let visibleImage = bounds.intersection(imageView.convert(viewport.bounds, from: viewport))
            guard let last = selectionInProgress.last, !visibleImage.isEmpty else { return }
            let clippedPoint = CGPoint(x: min(max(imagePoint.x, visibleImage.minX), visibleImage.maxX),
                                       y: min(max(imagePoint.y, visibleImage.minY), visibleImage.maxY))
            let point = normalizedImagePoint(clippedPoint)
            let distance = hypot((point.x - last.x) * bounds.width, (point.y - last.y) * bounds.height) * magnification
            guard point != last, distance >= minimumSpacing else { return }
            if selectionInProgress.count == 1024 {
                selectionInProgress = stride(from: 0, to: selectionInProgress.count, by: 2).map { selectionInProgress[$0] }
            }
            selectionInProgress.append(point)
        }

        private func normalizedImagePoint(_ point: CGPoint) -> CGPoint {
            PiriAttachmentImageGeometry.normalizedPoint(point, in: imageView.bounds, flipped: imageView.isFlipped)
        }

        private func updateSelectionOverlay() {
            if selectionInProgress.count > 1 {
                selectionOverlay.trail = .init(points: selectionInProgress, isClosed: false)
            } else {
                selectionOverlay.trail = committedSelection.map { .init(points: $0.normalizedOutline, isClosed: true) }
            }
        }

        override func layout() {
            super.layout()
            updateFit()
        }

        override func magnify(with event: NSEvent) {
            fitting = false
            super.magnify(with: event)
            window?.invalidateCursorRects(for: viewport)
            publishViewport()
        }

        override func reflectScrolledClipView(_ clipView: NSClipView) {
            super.reflectScrolledClipView(clipView)
            if clipView === viewport { publishViewport() }
        }

        func apply(_ action: PiriAttachmentImageZoom.Action) {
            switch action {
            case .fit:
                fitting = true
                updateFit(center: true)
            case .actualSize:
                fitting = false
                zoomAroundCenter(1)
            case .relative(let factor):
                fitting = false
                zoomAroundCenter(magnification * factor)
            }
            publishViewport()
        }

        private func updateFit(center: Bool = false) {
            guard let target = PiriAttachmentImageGeometry.fit(image: imageView.frame.size, viewport: viewport.frame.size) else { return }
            let minimum = min(target, 0.125)
            if minMagnification != minimum { minMagnification = minimum }
            if fitting, center || abs(magnification - target) > 0.0001 {
                zoomAroundCenter(target)
                let bounds = viewport.bounds
                viewport.pan(to: CGPoint(x: imageView.frame.midX - bounds.width / 2,
                                         y: imageView.frame.midY - bounds.height / 2))
            }
            publishViewport()
        }

        private func zoomAroundCenter(_ scale: CGFloat) {
            let bounds = viewport.bounds
            setMagnification(min(max(scale, minMagnification), maxMagnification),
                             centeredAt: CGPoint(x: bounds.midX, y: bounds.midY))
            window?.invalidateCursorRects(for: viewport)
        }

        private func publishViewport() {
            onViewportChanged?(.init(scale: magnification, minimum: minMagnification, fitting: fitting, hasText: hasText))
        }
    }

    private final class RegionOverlay: NSView {
        struct Trail: Equatable {
            let points: [CGPoint]
            let isClosed: Bool
        }

        var trail: Trail? {
            didSet {
                guard oldValue != trail else { return }
                let justClosed = trail?.isClosed == true && oldValue?.isClosed != true
                needsDisplay = true
                if justClosed, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    wantsLayer = true
                    if let layer {
                        let settle = CABasicAnimation(keyPath: "opacity")
                        settle.fromValue = Float(0.72)
                        settle.toValue = Float(1.0)
                        settle.duration = 0.20
                        settle.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                        layer.add(settle, forKey: "settleOpacity")
                    }
                }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext,
                  let trail, trail.points.count > 1 else { return }
            let displayScale = max(0.01, convert(CGSize(width: 1, height: 1), to: nil).width)
            let mapped = trail.points.map {
                PiriAttachmentImageGeometry.drawingPoint($0, in: bounds, flipped: isFlipped)
            }
            PiriOpticalLassoRenderer.draw(
                points: mapped,
                closed: trail.isClosed,
                cursorTip: trail.isClosed ? nil : mapped.last,
                in: context,
                bounds: bounds,
                displayScale: displayScale,
                dimOutsideClosed: true,
                veilOpacity: 1
            )
        }
    }

    private final class PreviewImageView: NSImageView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private final class PanClipView: NSClipView {
        weak var canvas: Canvas?
        private var drag: (mouse: CGPoint, origin: CGPoint)?

        private var handlesPan: Bool {
            guard let canvas else { return false }
            return canvas.canPan && !canvas.selectsText
        }

        override func constrainBoundsRect(_ proposed: CGRect) -> CGRect {
            guard let documentView, !documentView.frame.isEmpty else { return super.constrainBoundsRect(proposed) }
            return PiriAttachmentImageGeometry.constrain(proposed, to: documentView.frame)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return handlesPan && hit != nil ? self : hit
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            if handlesPan { addCursorRect(visibleRect, cursor: .openHand) }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            handlesPan || event?.type == .leftMouseDown || super.acceptsFirstMouse(for: event)
        }

        override func mouseDown(with event: NSEvent) {
            guard handlesPan else {
                super.mouseDown(with: event)
                return
            }
            drag = (event.locationInWindow, bounds.origin)
            NSCursor.closedHand.set()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let drag, let canvas else {
                super.mouseDragged(with: event)
                return
            }
            let point = event.locationInWindow
            let delta = CGSize(width: point.x - drag.mouse.x, height: point.y - drag.mouse.y)
            pan(to: PiriAttachmentImageGeometry.drag(from: drag.origin, by: delta, scale: canvas.magnification,
                                                    flipped: isFlipped))
            NSCursor.closedHand.set()
        }

        override func mouseUp(with event: NSEvent) {
            guard drag != nil else {
                super.mouseUp(with: event)
                return
            }
            drag = nil
            (handlesPan ? NSCursor.openHand : NSCursor.arrow).set()
        }

        func pan(to point: CGPoint) {
            scroll(to: constrainBoundsRect(CGRect(origin: point, size: bounds.size)).origin)
            canvas?.reflectScrolledClipView(self)
        }
    }

    @MainActor
    final class Coordinator: NSObject, ImageAnalysisOverlayViewDelegate {
        var onViewportChanged: ((PiriAttachmentImageMetrics) -> Void)?
        var captureSelection: ((String) -> Void)?
        var lastZoom: UUID?
        private weak var canvas: Canvas?
        private weak var overlay: ImageAnalysisOverlayView?
        private var analysisTask: Task<Void, Never>?
        private var previousSelection = ""
        private var previousViewport: PiriAttachmentImageMetrics?

        func attach(to canvas: Canvas) {
            let overlay = ImageAnalysisOverlayView(self)
            overlay.preferredInteractionTypes = .textSelection
            overlay.isHidden = true
            overlay.trackingImageView = canvas.imageView
            overlay.frame = canvas.imageView.bounds
            overlay.autoresizingMask = [.width, .height]
            canvas.imageView.addSubview(overlay)
            self.canvas = canvas
            self.overlay = overlay
        }

        func setTextMode(_ enabled: Bool) {
            guard let canvas, let overlay, canvas.selectsText != enabled else { return }
            canvas.selectsText = enabled
            overlay.isHidden = !enabled
            if !enabled {
                overlay.resetSelection()
                textSelectionDidChange(overlay)
            }
        }

        func analyze(_ image: NSImage) {
            guard let overlay else { return }
            analysisTask?.cancel()
            overlay.resetSelection()
            overlay.analysis = nil
            canvas?.hasText = false
            analysisTask = Task { [weak self, weak overlay] in
                let analyzer = ImageAnalyzer()
                let result = try? await analyzer.analyze(image, orientation: .up, configuration: .init(.text))
                guard !Task.isCancelled, let result, result.hasResults(for: .text) else { return }
                overlay?.analysis = result
                self?.canvas?.hasText = true
            }
        }

        func textSelectionDidChange(_ overlayView: ImageAnalysisOverlayView) {
            DispatchQueue.main.async { [weak self, weak overlayView] in
                guard let self, let overlayView, overlay === overlayView else { return }
                let text = canvas?.selectsText == true
                    ? overlayView.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    : ""
                guard text != previousSelection else { return }
                previousSelection = text
                captureSelection?(text)
            }
        }

        func clearTextSelection() {
            overlay?.resetSelection()
            guard !previousSelection.isEmpty else { return }
            previousSelection = ""
            captureSelection?("")
        }

        func publishViewport(_ viewport: PiriAttachmentImageMetrics) {
            guard previousViewport != viewport else { return }
            previousViewport = viewport
            DispatchQueue.main.async { [weak self] in
                guard self?.previousViewport == viewport else { return }
                self?.onViewportChanged?(viewport)
            }
        }

        func cancel() {
            analysisTask?.cancel()
            canvas = nil
            overlay?.delegate = nil
            overlay = nil
        }
    }
}

private struct PiriAttachmentPDFPreview: NSViewRepresentable {
    let url: URL
    let captureSelection: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(captureSelection: captureSelection) }

    func makeNSView(context: Context) -> Surface {
        let surface = Surface()
        context.coordinator.observe(surface.pdf)
        return surface
    }

    func updateNSView(_ surface: Surface, context: Context) {
        let coordinator = context.coordinator
        coordinator.captureSelection = captureSelection
        if surface.url != url {
            surface.load(url)
            coordinator.publishSelection()
        }
    }

    static func dismantleNSView(_ surface: Surface, coordinator: Coordinator) {
        coordinator.stopObserving()
        surface.pdf.document = nil
    }

    final class Surface: NSView {
        let pdf = PDFView()
        private let unavailable = NSTextField(labelWithString: "无法预览此 PDF")
        private(set) var url: URL?

        init() {
            super.init(frame: .zero)
            pdf.displayMode = .singlePageContinuous
            pdf.displayDirection = .vertical
            pdf.backgroundColor = .clear
            pdf.pageBreakMargins = .init(top: 8, left: 12, bottom: 8, right: 12)
            pdf.translatesAutoresizingMaskIntoConstraints = false
            addSubview(pdf)

            unavailable.textColor = .secondaryLabelColor
            unavailable.translatesAutoresizingMaskIntoConstraints = false
            unavailable.isHidden = true
            addSubview(unavailable)
            NSLayoutConstraint.activate([
                pdf.topAnchor.constraint(equalTo: topAnchor),
                pdf.bottomAnchor.constraint(equalTo: bottomAnchor),
                pdf.leadingAnchor.constraint(equalTo: leadingAnchor),
                pdf.trailingAnchor.constraint(equalTo: trailingAnchor),
                unavailable.centerXAnchor.constraint(equalTo: centerXAnchor),
                unavailable.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Use init()") }

        func load(_ url: URL) {
            let document = PDFDocument(url: url)
            self.url = url
            pdf.document = document
            pdf.autoScales = true
            pdf.isHidden = document == nil
            unavailable.isHidden = document != nil
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var captureSelection: (String) -> Void
        private weak var pdf: PDFView?
        private var previousSelection = ""

        init(captureSelection: @escaping (String) -> Void) {
            self.captureSelection = captureSelection
        }

        func observe(_ view: PDFView) {
            pdf = view
            NotificationCenter.default.addObserver(
                self, selector: #selector(selectionChanged(_:)), name: .PDFViewSelectionChanged, object: view
            )
        }

        func stopObserving() {
            NotificationCenter.default.removeObserver(self, name: .PDFViewSelectionChanged, object: pdf)
            pdf = nil
        }

        @objc private func selectionChanged(_ notification: Notification) { publishSelection() }

        func publishSelection() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let pdf else { return }
                let text = pdf.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard text != previousSelection else { return }
                previousSelection = text
                captureSelection(text)
            }
        }
    }
}

private struct PiriAttachmentQuickLook: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        guard let preview = QLPreviewView(frame: .zero, style: .normal) else {
            let label = NSTextField(labelWithString: "无法预览此附件")
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            return label
        }
        preview.autostarts = false
        preview.shouldCloseWithWindow = false
        return preview
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let preview = view as? QLPreviewView, preview.previewItem?.previewItemURL != url else { return }
        preview.previewItem = url as NSURL
    }

    static func dismantleNSView(_ view: NSView, coordinator: Void) {
        (view as? QLPreviewView)?.close()
    }
}
