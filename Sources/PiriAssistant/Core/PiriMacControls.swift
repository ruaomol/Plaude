import AppKit
import ApplicationServices
import CoreWLAN
import IOKit.ps
import Network

/// Reads macOS device state and opens or operates the matching system setting.
@MainActor
enum PiriMacControls {
    enum Pane: String, CaseIterable {
        case displays, sound, battery, network, wifi, bluetooth, focus, accessibility, privacy, storage
        case appearance, notifications, wallpaper, keyboard, trackpad, mouse
        case softwareUpdate = "software_update"
        case dateTime = "date_time"
        case location, microphone, automation
        case screenRecording = "screen_recording"
        case inputMonitoring = "input_monitoring"

        var entry: (title: String, destination: String) {
            switch self {
            case .displays: ("显示器", "com.apple.Displays-Settings.extension")
            case .sound: ("声音", "com.apple.Sound-Settings.extension")
            case .battery: ("电池与能耗", "com.apple.preference.battery")
            case .network: ("网络", "com.apple.preference.network")
            case .wifi: ("Wi-Fi", "com.apple.wifi-settings-extension")
            case .bluetooth: ("蓝牙", "com.apple.BluetoothSettings")
            case .focus: ("专注模式", "com.apple.Focus-Settings.extension")
            case .accessibility: ("辅助功能", "com.apple.Accessibility-Settings.extension")
            case .privacy: ("隐私与安全性", "com.apple.settings.PrivacySecurity.extension")
            case .storage: ("储存空间", "com.apple.settings.Storage")
            case .appearance: ("外观", "com.apple.Appearance-Settings.extension")
            case .notifications: ("通知", "com.apple.Notifications-Settings.extension")
            case .wallpaper: ("墙纸", "com.apple.Wallpaper-Settings.extension")
            case .keyboard: ("键盘", "com.apple.Keyboard-Settings.extension")
            case .trackpad: ("触控板", "com.apple.Trackpad-Settings.extension")
            case .mouse: ("鼠标", "com.apple.Mouse-Settings.extension")
            case .softwareUpdate: ("软件更新", "com.apple.Software-Update-Settings.extension")
            case .dateTime: ("日期与时间", "com.apple.preference.datetime")
            case .location: ("定位服务", "com.apple.preference.security?Privacy_LocationServices")
            case .microphone: ("麦克风权限", "com.apple.preference.security?Privacy_Microphone")
            case .automation: ("自动化权限", "com.apple.preference.security?Privacy_Automation")
            case .screenRecording: ("屏幕录制权限", "com.apple.preference.security?Privacy_ScreenCapture")
            case .inputMonitoring: ("输入监控权限", "com.apple.preference.security?Privacy_ListenEvent")
            }
        }
    }

    private enum Operation: String {
        case battery, storage, network, wifi, brightness
        case openSettings = "open_settings"
    }

    private enum BrightnessRequest {
        case read, set(Double), adjust(Double)

        init(_ arguments: [String: Any]) throws {
            switch (arguments["level"], arguments["delta"]) {
            case (nil, nil): self = .read
            case (let level?, nil): self = .set(try Self.percent(level, range: 0...100))
            case (nil, let delta?): self = .adjust(try Self.percent(delta, range: -100...100))
            default: throw Failure("请只提供目标亮度或调整幅度。")
            }
        }

        func target(from current: Double) -> Double? {
            switch self {
            case .read: nil
            case .set(let level): level
            case .adjust(let delta): min(100, max(0, current + delta))
            }
        }

        private static func percent(_ raw: Any, range: ClosedRange<Double>) throws -> Double {
            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  value.doubleValue.isFinite, range.contains(value.doubleValue) else {
                throw Failure("亮度百分比需要介于 \(Int(range.lowerBound)) 和 \(Int(range.upperBound)) 之间。")
            }
            return value.doubleValue
        }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static let settingsBundleID = "com.apple.systempreferences"
    private static let brightnessLabels = Set(["brightness", "亮度", "螢幕亮度", "屏幕亮度", "显示器亮度", "明るさ",
                                               "luminosité", "helligkeit", "brillo", "luminosità", "brilho", "밝기"])

    static func handle(_ arguments: [String: Any], valid: @escaping () -> Bool,
                       onOpened: (@MainActor (NSRunningApplication) -> Void)? = nil) async -> PiToolResult {
        do {
            try check(valid)
            guard let raw = arguments["action"] as? String, let operation = Operation(rawValue: raw) else {
                throw Failure("请指定要查询或调整的 Mac 设置。")
            }
            switch operation {
            case .battery: return try battery()
            case .storage: return try storage(path: arguments["path"])
            case .network: return try await network(valid: valid)
            case .wifi: return try await wifi(mode: arguments["mode"], valid: valid)
            case .brightness: return try await brightness(BrightnessRequest(arguments), valid: valid)
            case .openSettings:
                guard let raw = arguments["pane"] as? String, let pane = Pane(rawValue: raw) else {
                    throw Failure("请指定要打开的系统设置页面。")
                }
                let app = try await openSettings(pane, activates: true, valid: valid)
                onOpened?(app)
                return result("系统设置", "已打开「\(pane.entry.title)」设置。", "gearshape")
            }
        } catch is CancellationError {
            return .init(text: "此次系统操作已过期。", ok: false)
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private static func battery() throws -> PiToolResult {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            throw Failure("macOS 暂时未能读取电源状态。")
        }
        let source = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?
        let descriptions = sources.compactMap {
            IOPSGetPowerSourceDescription(snapshot, $0)?.takeUnretainedValue() as? [String: Any]
        }
        let battery = descriptions.first {
            $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType || $0[kIOPSTransportTypeKey] as? String == kIOPSInternalType
        }
        let sourceText = switch source {
        case kIOPSACPowerValue: "交流电源"
        case kIOPSBatteryPowerValue: "电池供电"
        case kIOPMUPSPowerKey: "不间断电源供电"
        default: "供电方式暂不可读"
        }
        guard let battery else {
            return result("电源", "当前供电：\(sourceText)。系统未报告内置电池。", "powerplug")
        }
        guard let current = battery[kIOPSCurrentCapacityKey] as? Double, current.isFinite, current >= 0,
              let maximum = battery[kIOPSMaxCapacityKey] as? Double, maximum.isFinite, maximum > 0 else {
            throw Failure("macOS 暂时未能读取电池电量。")
        }
        let charge = Int((min(1, current / maximum) * 100).rounded())
        let charging = battery[kIOPSIsChargingKey] as? Bool == true
        let full = battery[kIOPSIsChargedKey] as? Bool == true
        var details = ["电量 \(charge)%", sourceText]
        if charging {
            details.append("正在充电")
            if let minutes = battery[kIOPSTimeToFullChargeKey] as? Int, minutes > 0 {
                details.append("约 \(minutes) 分钟充满")
            }
        } else if full {
            details.append("已充满")
        } else if source == kIOPSACPowerValue {
            details.append("当前未充电")
        }
        return result("电池", details.joined(separator: " · "), charging ? "battery.100percent.bolt" : "battery.100percent")
    }

    private static func storage(path: Any?) throws -> PiToolResult {
        let url: URL
        if let path {
            guard let raw = path as? String, !raw.utf8.contains(0), raw.hasPrefix("/") || raw.hasPrefix("~/") || raw == "~" else {
                throw Failure("请指定这个磁盘上的绝对路径，可填写 /Volumes 下的磁盘目录。")
            }
            url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
        } else {
            url = FileManager.default.homeDirectoryForCurrentUser
        }
        let volume = try url.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        guard let free = volume.volumeAvailableCapacity, free >= 0, let total = volume.volumeTotalCapacity, total > 0 else {
            throw Failure("macOS 暂时没有返回这个磁盘的容量。")
        }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let title = volume.volumeLocalizedName ?? "储存空间"
        let freeText = formatter.string(fromByteCount: Int64(free))
        let totalText = formatter.string(fromByteCount: Int64(total))
        return result(title, "「\(title)」可用 \(freeText)，总容量 \(totalText)。", "internaldrive")
    }

    private static func network(valid: () -> Bool) async throws -> PiToolResult {
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "local.piri.network-state")
        let (updates, feed) = AsyncStream<NWPath>.makeStream(bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { path in feed.yield(path) }
        monitor.start(queue: queue)
        let timeout = DispatchWorkItem { feed.finish() }
        queue.asyncAfter(deadline: .now() + 1.5, execute: timeout)
        defer {
            timeout.cancel()
            monitor.cancel()
            feed.finish()
        }
        var paths = updates.makeAsyncIterator()
        let latest = await paths.next()
        try check(valid)
        guard let latest else { throw Failure("macOS 暂时未能读取网络状态。") }
        let summary: String
        switch latest.status {
        case .satisfied:
            let routes: [(NWInterface.InterfaceType, String)] = [(.wifi, "Wi-Fi"), (.wiredEthernet, "以太网"), (.cellular, "蜂窝网络")]
            let active = routes.compactMap { latest.usesInterfaceType($0.0) ? $0.1 : nil }
            summary = active.isEmpty ? "有可用的网络路径。" : "当前网络路径：\(active.joined(separator: "、"))。"
        case .requiresConnection: summary = "网络路径需要进一步连接。"
        case .unsatisfied: summary = "当前没有可用的网络路径。"
        @unknown default: summary = "当前网络状态无法识别。"
        }
        let wifi = CWWiFiClient.shared().interface().map { $0.powerOn() ? "Wi-Fi 已开启。" : "Wi-Fi 已关闭。" } ?? ""
        return result("网络状态", summary + wifi, "network")
    }

    private static func wifi(mode: Any?, valid: () -> Bool) async throws -> PiToolResult {
        guard let interface = CWWiFiClient.shared().interface() else { throw Failure("本机没有可用的 Wi-Fi 接口。") }
        if let mode {
            guard let mode = mode as? String, mode == "on" || mode == "off" else {
                throw Failure("请选择开启或关闭 Wi-Fi。")
            }
            let enabled = mode == "on"
            try check(valid)
            if interface.powerOn() != enabled {
                do { try interface.setPower(enabled) }
                catch { throw Failure("macOS 未接受 Wi-Fi 设置。\(error.localizedDescription)") }
                for _ in 0..<10 where interface.powerOn() != enabled {
                    try await Task.sleep(for: .milliseconds(50))
                    try check(valid)
                }
            }
            guard interface.powerOn() == enabled else { throw Failure("macOS 未确认 Wi-Fi 状态已改变。") }
        }
        let enabled = interface.powerOn()
        return result("Wi-Fi", enabled ? "Wi-Fi 已开启。" : "Wi-Fi 已关闭。", enabled ? "wifi" : "wifi.slash")
    }

    private static func brightness(_ request: BrightnessRequest, valid: () -> Bool) async throws -> PiToolResult {
        guard AXIsProcessTrusted() else {
            throw Failure("请在「系统设置 → 隐私与安全性 → 辅助功能」允许 Plaude 读取或调整显示器亮度。")
        }
        let wasRunning = NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleID)
            .contains { !$0.isTerminated }
        let app = try await openSettings(.displays, activates: false, valid: valid)
        defer {
            if !wasRunning, !app.isActive { _ = app.terminate() }
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.10)
        for _ in 0..<14 {
            try check(valid)
            if let slider = brightnessSlider(in: root), let before = SliderRange(slider) {
                guard let target = request.target(from: before.percent) else {
                    return result("显示器亮度", "当前显示器亮度 \(Int(before.percent.rounded()))%。", "sun.max")
                }
                try check(valid)
                let raw = before.minimum + (before.maximum - before.minimum) * target / 100
                guard AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, NSNumber(value: raw)) == .success else {
                    throw Failure("macOS 未接受显示器亮度调整。")
                }
                for _ in 0..<8 {
                    try check(valid)
                    if let fresh = SliderRange(slider), abs(fresh.percent - target) <= 2 {
                        return result("显示器亮度", "显示器亮度已设为 \(Int(fresh.percent.rounded()))%。", "sun.max")
                    }
                    try await Task.sleep(for: .milliseconds(60))
                }
                throw Failure("macOS 未确认亮度已调整到指定值。")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure("当前显示器未向 macOS 提供可用的亮度滑块。可在显示器设置或使用显示器自身的控制键调整。")
    }

    @MainActor private struct SliderRange {
        let minimum: Double
        let maximum: Double
        let percent: Double

        init?(_ element: AXUIElement) {
            guard let value = PiriMacControls.attribute(element, kAXValueAttribute) as? Double,
                  let minimum = PiriMacControls.attribute(element, kAXMinValueAttribute) as? Double,
                  let maximum = PiriMacControls.attribute(element, kAXMaxValueAttribute) as? Double,
                  value.isFinite, minimum.isFinite, maximum.isFinite, maximum > minimum,
                  (minimum...maximum).contains(value) else { return nil }
            self.minimum = minimum
            self.maximum = maximum
            percent = 100 * (value - minimum) / (maximum - minimum)
        }
    }

    private static func brightnessSlider(in root: AXUIElement) -> AXUIElement? {
        let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
        var pending = Array(windows.reversed())
        var visited = Set<AXUIElement>()
        var matches: [AXUIElement] = []
        while let element = pending.popLast(), visited.count < 400 {
            guard visited.insert(element).inserted else { continue }
            let role = attribute(element, kAXRoleAttribute) as? String
            if role == kAXSliderRole as String {
                let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute].compactMap {
                    (attribute(element, $0) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                }
                if names.contains(where: { brightnessLabels.contains($0) || $0 == "brightnessslider" }) {
                    matches.append(element)
                }
            }
            let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            pending.append(contentsOf: children.reversed())
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func openSettings(_ pane: Pane, activates: Bool, valid: () -> Bool) async throws -> NSRunningApplication {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(withBundleIdentifier: settingsBundleID),
              Bundle(url: app)?.bundleIdentifier == settingsBundleID,
              let route = URL(string: "x-apple.systempreferences:\(pane.entry.destination)") else {
            throw Failure("无法定位 macOS 系统设置。")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        configuration.addsToRecentItems = false
        try check(valid)
        let running = try await workspace.open([route], withApplicationAt: app, configuration: configuration)
        guard running.bundleIdentifier == settingsBundleID, !running.isTerminated else {
            throw Failure("macOS 未返回系统设置进程。")
        }
        return running
    }

    private static func check(_ valid: () -> Bool) throws {
        guard valid(), !Task.isCancelled else { throw CancellationError() }
    }

    private static func result(_ title: String, _ detail: String, _ symbol: String) -> PiToolResult {
        .init(text: detail, replyCard: .action(.init(title: title, detail: detail, symbol: symbol)))
    }
}
