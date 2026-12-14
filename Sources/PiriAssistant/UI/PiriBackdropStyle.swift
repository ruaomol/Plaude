import AppKit
import Combine
import ImageIO
import ScreenCaptureKit
import SwiftUI

/// Adaptive ink polarity and surface material (pure Clear Liquid Glass vs. silky Frosted Glass)
/// computed from the real desktop/window pixels behind a floating Piri surface.
struct PiriBackdropStyle: Equatable, Sendable {
    struct Metrics: Equatable, Sendable {
        let meanLuma: Double
        let darkFraction: Double
        let brightFraction: Double
        let midToneFraction: Double
        let lumaStdDev: Double
        let edgeEnergy: Double
        let strongEdgeFraction: Double
        let tileLumaP15: Double
        let tileLumaP85: Double

        var tileLumaSpan: Double { max(0, tileLumaP85 - tileLumaP15) }
    }

    let isDark: Bool
    let prefersFrosted: Bool

    init(isDark: Bool, prefersFrosted: Bool = false) {
        self.isDark = isDark
        self.prefersFrosted = prefersFrosted
    }

    var colorScheme: ColorScheme { isDark ? .dark : .light }
    var frostLevel: CGFloat { prefersFrosted ? 1 : 0 }

    var textShadowOpacity: Double {
        guard isDark else { return 0 }
        return prefersFrosted ? 0.10 : 0.32
    }

    static let lightInk = Self(isDark: true, prefersFrosted: false)
    static let darkInk = Self(isDark: false, prefersFrosted: false)
    static let frostedDark = Self(isDark: true, prefersFrosted: true)
    static let frostedLight = Self(isDark: false, prefersFrosted: true)

    /// Claude Duet uses opaque warm cream paper (`#F7F6F2` / `#FBFBF9`) that stays crisp over any desktop
    /// wallpaper or dark app window. Only enters dark mode when Plaude's explicit app appearance is `.darkAqua`.
    @MainActor static var cuetDefault: Self {
        NSApp?.appearance?.name == .darkAqua ? .frostedDark : .frostedLight
    }

    /// Silky optical transition curve for Clear Liquid Glass <-> Frosted Glass & polarity shifts.
    static func transitionAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeInOut(duration: 0.16)
            : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.48)
    }

    /// Backwards-compatible summary classifier for callers and fixtures providing global luminance stats.
    static func classify(meanLuma: Double, darkFraction: Double, lumaStdDev: Double) -> Self {
        let estimatedBright = meanLuma > 0.72 ? min(1, max(0, (meanLuma - 0.55) / 0.40)) : max(0, lumaStdDev - 0.14)
        let estimatedMid = (0.34...0.72).contains(meanLuma) ? 0.55 : min(0.5, lumaStdDev * 1.2)
        let estimatedEdge = lumaStdDev > 0.18 ? lumaStdDev * 0.42 : lumaStdDev * 0.22
        let p15 = max(0, meanLuma - lumaStdDev * 1.15)
        let p85 = min(1, meanLuma + lumaStdDev * 1.15)
        return classify(
            Metrics(
                meanLuma: meanLuma,
                darkFraction: darkFraction,
                brightFraction: estimatedBright,
                midToneFraction: estimatedMid,
                lumaStdDev: lumaStdDev,
                edgeEnergy: estimatedEdge,
                strongEdgeFraction: estimatedEdge * 1.4,
                tileLumaP15: p15,
                tileLumaP85: p85
            ),
            previous: nil
        )
    }

    /// Multi-signal optical legibility classifier with Schmitt-trigger hysteresis to prevent flickering.
    static func classify(_ metrics: Metrics, previous: PiriBackdropStyle? = nil) -> Self {
        let isDark: Bool
        if let previous {
            if previous.isDark {
                // Stay in light-ink (dark) mode unless the backdrop is clearly bright and calm.
                let switchToLight = metrics.meanLuma > 0.66
                    && metrics.darkFraction < 0.20
                    && metrics.lumaStdDev < 0.16
                isDark = !switchToLight
            } else {
                // Stay in dark-ink (light) mode until the backdrop becomes genuinely darker or busy.
                let switchToDark = metrics.meanLuma < 0.58
                    || metrics.darkFraction > 0.28
                    || metrics.lumaStdDev > 0.21
                isDark = switchToDark
            }
        } else {
            isDark = metrics.meanLuma < 0.62 || metrics.darkFraction > 0.25 || metrics.lumaStdDev > 0.19
        }

        let wasFrosted = previous?.prefersFrosted ?? false
        let clearIsReadable: Bool
        if isDark {
            if wasFrosted {
                // Exit frosted -> clear only when the dark backdrop is comfortably dark, uniform, and calm.
                clearIsReadable = metrics.meanLuma < 0.35
                    && metrics.tileLumaP85 < 0.44
                    && metrics.brightFraction < 0.06
                    && metrics.lumaStdDev < 0.115
                    && metrics.tileLumaSpan < 0.24
                    && metrics.edgeEnergy < 0.042
                    && metrics.strongEdgeFraction < 0.06
            } else {
                // Enter frosted eagerly as soon as bright patches, mid-tones, or sharp edges threaten legibility.
                clearIsReadable = metrics.meanLuma < 0.41
                    && metrics.tileLumaP85 < 0.50
                    && metrics.brightFraction < 0.10
                    && metrics.lumaStdDev < 0.14
                    && metrics.tileLumaSpan < 0.30
                    && metrics.edgeEnergy < 0.052
                    && metrics.strongEdgeFraction < 0.085
            }
        } else {
            // For bright surfaces: crisp dark ink works on calm, soft-pastel clear glass (meanLuma ~0.70-0.86),
            // while pure/near-white app windows (>= 0.87, e.g. QQ/web/documents) or anything with text/UI clutter
            // automatically frosts into sleek light frosted glass so text and window bounds stay unmistakably clear.
            if wasFrosted {
                clearIsReadable = metrics.meanLuma > 0.72
                    && metrics.meanLuma < 0.84
                    && metrics.tileLumaP15 > 0.68
                    && metrics.darkFraction < 0.04
                    && metrics.lumaStdDev < 0.082
                    && metrics.tileLumaSpan < 0.18
                    && metrics.edgeEnergy < 0.034
                    && metrics.strongEdgeFraction < 0.045
            } else {
                clearIsReadable = metrics.meanLuma > 0.69
                    && metrics.meanLuma < 0.87
                    && metrics.tileLumaP15 > 0.64
                    && metrics.darkFraction < 0.065
                    && metrics.lumaStdDev < 0.105
                    && metrics.tileLumaSpan < 0.23
                    && metrics.edgeEnergy < 0.044
                    && metrics.strongEdgeFraction < 0.065
            }
        }

        return Self(isDark: isDark, prefersFrosted: !clearIsReadable)
    }

    /// Extracts luminance, local edge-density, and 4x4 spatial uniformity statistics from an RGBA8 CGImage.
    static func measure(_ image: CGImage) -> Metrics? {
        let size = 48
        let bytesPerRow = size * 4
        var raw = [UInt8](repeating: 0, count: bytesPerRow * size)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: &raw,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        let pixelCount = size * size
        var lumas = [Double](repeating: 0, count: pixelCount)
        var sum = 0.0
        var sumSq = 0.0
        var darkCount = 0
        var brightCount = 0
        var midCount = 0

        let tileGrid = 4
        let tileSize = size / tileGrid
        var tileSums = [Double](repeating: 0, count: tileGrid * tileGrid)
        let pixelsPerTile = Double(tileSize * tileSize)

        for y in 0..<size {
            let tileRow = (y / tileSize) * tileGrid
            let rowStart = y * size
            for x in 0..<size {
                let idx = rowStart + x
                let offset = idx * 4
                let r = Double(raw[offset]) / 255.0
                let g = Double(raw[offset + 1]) / 255.0
                let b = Double(raw[offset + 2]) / 255.0
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                lumas[idx] = luma
                sum += luma
                sumSq += luma * luma
                if luma < 0.48 { darkCount += 1 }
                if luma > 0.72 { brightCount += 1 }
                if luma >= 0.34 && luma <= 0.72 { midCount += 1 }
                tileSums[tileRow + (x / tileSize)] += luma
            }
        }

        // Spatial gradient energy (detects comic/manga lines, halftone dots, underlying app text, icons, borders).
        var edgeSum = 0.0
        var strongEdgeCount = 0
        let edgeSamples = (size - 1) * (size - 1)
        for y in 0..<(size - 1) {
            let row = y * size
            let nextRow = (y + 1) * size
            for x in 0..<(size - 1) {
                let c = lumas[row + x]
                let grad = (abs(lumas[row + x + 1] - c) + abs(lumas[nextRow + x] - c)) * 0.5
                edgeSum += grad
                if grad > 0.12 { strongEdgeCount += 1 }
            }
        }

        let sortedTiles = tileSums.map { $0 / pixelsPerTile }.sorted()
        let p15Index = max(0, min(sortedTiles.count - 1, 2))   // ~15th percentile of 16 tiles
        let p85Index = max(0, min(sortedTiles.count - 1, 13))  // ~85th percentile of 16 tiles

        let mean = sum / Double(pixelCount)
        let variance = max(0, sumSq / Double(pixelCount) - mean * mean)
        return Metrics(
            meanLuma: mean,
            darkFraction: Double(darkCount) / Double(pixelCount),
            brightFraction: Double(brightCount) / Double(pixelCount),
            midToneFraction: Double(midCount) / Double(pixelCount),
            lumaStdDev: sqrt(variance),
            edgeEnergy: edgeSum / Double(edgeSamples),
            strongEdgeFraction: Double(strongEdgeCount) / Double(edgeSamples),
            tileLumaP15: sortedTiles[p15Index],
            tileLumaP85: sortedTiles[p85Index]
        )
    }

    /// Computes optimal ink polarity and glass material from an RGBA8 CGImage.
    static func analyze(_ image: CGImage, previous: PiriBackdropStyle? = nil) -> Self {
        guard let metrics = measure(image) else { return previous ?? .frostedDark }
        return classify(metrics, previous: previous)
    }
}

/// Samples the real desktop/window pixels behind a floating Piri surface without ever triggering a TCC prompt.
@MainActor
enum PiriBackdropSampler {
    private static var wallpaperImageCache: [URL: CGImage] = [:]

    /// Resolves Cuet's paper polarity from Plaude's explicit appearance (light by default) instead of
    /// flipping dark whenever the floating panel happens to sit above a dark desktop window or wallpaper.
    static func sample(
        screenRect appKitRect: CGRect,
        on screen: NSScreen,
        previous: PiriBackdropStyle? = nil
    ) async -> PiriBackdropStyle {
        PiriBackdropStyle.cuetDefault
    }

    /// One SDR frame of the requested region, excluding this application and the pointer.
    static func captureRegion(screenRect appKitRect: CGRect, on screen: NSScreen, pixelSize: CGSize) async -> CGImage? {
        guard let displayID = PiriGestureGeometry.displayID(for: screen) else { return nil }
        let quartzRect = PiriGestureGeometry.quartz(appKitRect)
        let displayBounds = CGDisplayBounds(displayID)
        let localRect = CGRect(
            x: max(0, quartzRect.minX - displayBounds.minX),
            y: max(0, quartzRect.minY - displayBounds.minY),
            width: min(displayBounds.width, max(24, quartzRect.width)),
            height: min(displayBounds.height, max(24, quartzRect.height))
        ).intersection(CGRect(origin: .zero, size: displayBounds.size))
        guard !localRect.isEmpty else { return nil }
        return await captureRegion(displayID: displayID, localRect: localRect, pixelSize: pixelSize)
    }

    private nonisolated static func captureRegion(displayID: CGDirectDisplayID, localRect: CGRect,
                                                  pixelSize: CGSize) async -> CGImage? {
        guard !Task.isCancelled,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              !Task.isCancelled, let display = content.displays.first(where: { $0.displayID == displayID }) else {
            return nil
        }
        let ownPID = getpid()
        let ownApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = localRect
        config.width = max(1, Int(pixelSize.width.rounded()))
        config.height = max(1, Int(pixelSize.height.rounded()))
        config.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Permission-safe fallback: checks if an underlying app window overlaps the surface (never triggers TCC).
    /// Over an unknown app window, safely frosts using system appearance; over pure desktop, samples the real wallpaper patch.
    private static func sampleFallbackWithoutScreenCapture(
        screenRect appKitRect: CGRect,
        on screen: NSScreen,
        previous: PiriBackdropStyle?
    ) -> PiriBackdropStyle {
        if hasUnderlyingAppWindow(overlapping: appKitRect) {
            let prefersDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return Self.frostedFallback(isDark: prefersDark)
        }
        if let url = NSWorkspace.shared.desktopImageURL(for: screen) {
            let thumb: CGImage?
            if let cached = wallpaperImageCache[url] {
                thumb = cached
            } else if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let created = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceThumbnailMaxPixelSize: 192,
                          kCGImageSourceCreateThumbnailWithTransform: true
                      ] as CFDictionary) {
                wallpaperImageCache[url] = created
                thumb = created
            } else {
                thumb = nil
            }
            if let thumb {
                let sf = screen.frame
                let nx = max(0, min(1, (appKitRect.minX - sf.minX) / max(1, sf.width)))
                let nw = max(0.05, min(1 - nx, appKitRect.width / max(1, sf.width)))
                // AppKit Y is bottom-up; CGImage Y is top-down.
                let ny = max(0, min(1, (sf.maxY - appKitRect.maxY) / max(1, sf.height)))
                let nh = max(0.05, min(1 - ny, appKitRect.height / max(1, sf.height)))
                let crop = CGRect(
                    x: nx * Double(thumb.width),
                    y: ny * Double(thumb.height),
                    width: max(1, nw * Double(thumb.width)),
                    height: max(1, nh * Double(thumb.height))
                ).integral
                let target = thumb.cropping(to: crop) ?? thumb
                return PiriBackdropStyle.analyze(target, previous: previous)
            }
        }
        return previous ?? .frostedDark
    }

    private static func frostedFallback(isDark: Bool) -> PiriBackdropStyle {
        isDark ? .frostedDark : .frostedLight
    }

    private static func hasUnderlyingAppWindow(overlapping appKitRect: CGRect) -> Bool {
        let quartzRect = PiriGestureGeometry.quartz(appKitRect)
        guard !quartzRect.isEmpty,
              let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            return false
        }
        let ownPID = getpid()
        let surfaceArea = max(1, quartzRect.width * quartzRect.height)
        for info in infoList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0.05,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            let overlap = bounds.intersection(quartzRect)
            if !overlap.isEmpty, (overlap.width * overlap.height) / surfaceArea > 0.14 {
                return true
            }
        }
        return false
    }
}

/// Continuously tracks the real desktop/window pixels behind a visible floating surface,
/// reacting immediately to app/space/screen changes and lightweight periodic updates while visible.
@MainActor
final class PiriBackdropMonitor {
    struct Target {
        let screenRect: CGRect
        let screen: NSScreen
    }

    private var targetProvider: (() -> Target?)?
    private var currentStyleProvider: (() -> PiriBackdropStyle)?
    private var onUpdate: ((PiriBackdropStyle) -> Void)?

    private var isActive = false
    private var observers: [NSObjectProtocol] = []
    private var sampleTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var lastSampleAt: CFTimeInterval = 0
    private var pendingUnfrostConfirmations = 0

    /// Starts live automatic backdrop tracking for a visible surface.
    func start(
        target: @escaping () -> Target?,
        currentStyle: @escaping () -> PiriBackdropStyle,
        onUpdate: @escaping (PiriBackdropStyle) -> Void
    ) {
        self.targetProvider = target
        self.currentStyleProvider = currentStyle
        self.onUpdate = onUpdate
        if !isActive {
            isActive = true
            installObservers()
            startPollingLoop()
        }
        requestSample(force: true)
    }

    /// Stops all sampling, timers, and system observers when the surface hides or dismisses.
    func stop() {
        guard isActive || sampleTask != nil || pollTask != nil else { return }
        isActive = false
        sampleTask?.cancel()
        sampleTask = nil
        pollTask?.cancel()
        pollTask = nil
        pendingUnfrostConfirmations = 0
        removeObservers()
    }

    /// Triggers an immediate or throttled resample (e.g. during window move, resize, or card height change).
    func requestSample(force: Bool = false, minInterval: CFTimeInterval = 0.16) {
        guard isActive else { return }
        let now = CACurrentMediaTime()
        if !force, now - lastSampleAt < minInterval { return }
        guard let target = targetProvider?(), !target.screenRect.isEmpty else { return }
        lastSampleAt = now

        let previous = currentStyleProvider?()
        sampleTask?.cancel()
        sampleTask = Task { [weak self] in
            let sampled = await PiriBackdropSampler.sample(
                screenRect: target.screenRect,
                on: target.screen,
                previous: previous
            )
            guard let self, self.isActive, !Task.isCancelled else { return }
            self.applySample(sampled)
        }
    }

    private func applySample(_ sampled: PiriBackdropStyle) {
        guard let current = currentStyleProvider?() else { return }
        guard sampled != current else {
            pendingUnfrostConfirmations = 0
            return
        }

        // Fast to protect legibility (entering frosted or flipping polarity happens immediately);
        // require one calm confirmation cycle before relaxing back from frosted -> clear to prevent transient flicker.
        if current.prefersFrosted && !sampled.prefersFrosted && current.isDark == sampled.isDark {
            pendingUnfrostConfirmations += 1
            if pendingUnfrostConfirmations < 2 {
                return
            }
        }
        pendingUnfrostConfirmations = 0
        onUpdate?(sampled)
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        let wsNotifications: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didWakeNotification
        ]
        for name in wsNotifications {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleBurstRefresh()
                }
            })
        }
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.requestSample(force: true)
                }
            }
        )
    }

    private func removeObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        for token in observers {
            ws.removeObserver(token)
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
    }

    /// App/Space switches often animate for ~120-250ms; sample immediately and once more after the desktop settles.
    private func scheduleBurstRefresh() {
        requestSample(force: true)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard let self, self.isActive else { return }
            self.requestSample(force: true)
        }
    }

    private func startPollingLoop() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // Event observers already react immediately to app, space, move, and resize changes.
                // Keep passive background sampling calm so ScreenCaptureKit never stalls 120Hz scrolling or dragging.
                try? await Task.sleep(for: .milliseconds(2600))
                guard let self, self.isActive, !Task.isCancelled else { return }
                self.requestSample(force: false, minInterval: 2.3)
            }
        }
    }
}
