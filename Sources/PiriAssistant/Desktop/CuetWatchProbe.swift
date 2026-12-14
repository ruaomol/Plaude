import AppKit
import ApplicationServices

/// Atticus watch(): local AX reads only. A stable page is not proof that a
/// task succeeded. "gone" requires a real prior sighting and complete reads.
struct CuetWatchProbe: @unchecked Sendable {
    enum Mode: String { case shows, gone, settled }
    struct Sample { let matches: Bool; let signature: Int }
    struct State {
        enum Progress: Equatable { case waiting, verifying, matched, lost }
        let mode: Mode
        private var seen = false
        private var hits = 0
        private var misses = 0
        private var previous: Int?

        init(mode: Mode) { self.mode = mode }
        mutating func read(_ sample: Sample?) -> Progress {
            guard let sample else {
                misses += 1
                hits = 0
                previous = nil
                return misses >= 3 ? .lost : .waiting
            }
            misses = 0
            if sample.matches { seen = true }
            let eligible: Bool
            switch mode {
            case .shows: eligible = sample.matches
            case .gone: eligible = seen && !sample.matches
            case .settled: eligible = previous == sample.signature
            }
            previous = sample.signature
            hits = eligible ? hits + 1 : 0
            return hits >= (mode == .settled ? 4 : 2) ? .matched : hits == 0 ? .waiting : .verifying
        }
    }

    private let window: AXUIElement
    private let pid: pid_t
    private let document: String?
    private let label: String
    private let region: CGRect?

    @MainActor init?(app: String?, binding: PiriVoiceWriteback.WindowBinding?, label: String, region: CGRect?) {
        guard AXIsProcessTrusted() else { return nil }
        if let app, !app.isEmpty, region == nil {
            let apps = NSWorkspace.shared.runningApplications.filter {
                $0.processIdentifier != getpid() && $0.activationPolicy == .regular &&
                [$0.localizedName, $0.bundleIdentifier, $0.bundleURL?.deletingPathExtension().lastPathComponent]
                    .contains { $0?.caseInsensitiveCompare(app) == .orderedSame }
            }
            guard apps.count == 1, let target = apps.first else { return nil }
            pid = target.processIdentifier
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.2)
            guard let raw = Self.value(application, kAXFocusedWindowAttribute) ?? Self.value(application, kAXMainWindowAttribute),
                  CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            window = raw as! AXUIElement
        } else if let binding, binding == PiriVoiceWriteback.captureWindowBinding() {
            pid = binding.process
            window = binding.window.reference
        } else { return nil }
        document = Self.value(window, kAXDocumentAttribute) as? String
        self.label = label
        self.region = region
    }

    private static func value(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
        return result
    }

    func read() -> Sample? {
        var actual: pid_t = 0
        guard AXUIElementGetPid(window, &actual) == .success, actual == pid,
              Self.value(window, kAXMinimizedAttribute) as? Bool != true,
              Self.value(window, kAXDocumentAttribute) as? String == document else { return nil }
        let deadline = Date().addingTimeInterval(1.5)
        var queue = [window], known: Set<AXUIElement> = [window]
        var index = 0, count = 0, matches = false
        var digest = Hasher()
        while index < queue.count {
            guard Date() < deadline, !Task.isCancelled else { return nil }
            let node = queue[index]
            index += 1
            guard let role = Self.value(node, kAXRoleAttribute) as? String else { return nil }
            if ["AXTextArea", "AXTextField", "AXSearchField", "AXComboBox"].contains(role) { continue }
            if let children = Self.value(node, kAXChildrenAttribute) as? [AXUIElement] {
                for child in children where known.insert(child).inserted {
                    guard queue.count < 2400 else { return nil }
                    queue.append(child)
                }
            }
            if let region {
                guard let raw = Self.value(node, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { continue }
                var point = CGPoint.zero
                guard AXValueGetValue(raw as! AXValue, .cgPoint, &point), region.contains(point) else { continue }
            }
            for key in role == "AXStaticText" ? [kAXValueAttribute] : [kAXTitleAttribute, kAXDescriptionAttribute] {
                guard let text = Self.value(node, key) as? String, !text.isEmpty else { continue }
                count += 1
                digest.combine(text)
                if !label.isEmpty && text.localizedCaseInsensitiveContains(label) { matches = true }
            }
        }
        guard count > 0 else { return nil }
        return Sample(matches: matches, signature: digest.finalize())
    }
}
