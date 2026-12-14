import AVFoundation
import AppKit
import ApplicationServices
import Combine
import Speech

@MainActor
package final class PiriPermissions: ObservableObject {
    package static let shared = PiriPermissions()

    @Published package private(set) var accessibility = AXIsProcessTrusted()
    @Published package private(set) var canPostEvents = CGPreflightPostEventAccess()
    @Published package private(set) var inputMonitoring = CGPreflightListenEventAccess()
    @Published package private(set) var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published package private(set) var speech = SFSpeechRecognizer.authorizationStatus()
    // Wake, dictation and manual setup can overlap while the system dialog is open.
    private static var pendingMicrophone: Task<Bool, Never>?
    private static var pendingSpeech: Task<Bool, Never>?

    static func microphoneAllowed() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        guard status == .notDetermined else { return status == .authorized }
        if let pendingMicrophone { return await pendingMicrophone.value }
        let request = Task { await AVCaptureDevice.requestAccess(for: .audio) }
        pendingMicrophone = request
        let result = await request.value
        pendingMicrophone = nil
        shared.refresh()
        return result
    }

    static func legacySpeechAllowed() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        guard status == .notDetermined else { return status == .authorized }
        if let pendingSpeech { return await pendingSpeech.value }
        let request = Task {
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        }
        pendingSpeech = request
        let result = await request.value
        pendingSpeech = nil
        shared.refresh()
        return result
    }

    private var timer: Timer?
    private var monitorCount = 0
    private var observers: [NSObjectProtocol] = []

    private init() {
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // The notification can arrive before macOS commits the changed authorization.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self?.refresh()
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
    }

    func beginMonitoring() {
        monitorCount += 1
        refresh()
        guard timer == nil else { return }
        let pollingTimer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        pollingTimer.tolerance = 0.2
        RunLoop.main.add(pollingTimer, forMode: .common)
        timer = pollingTimer
    }

    func endMonitoring() {
        monitorCount = max(0, monitorCount - 1)
        guard monitorCount == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let ax = AXIsProcessTrusted()
        let post = CGPreflightPostEventAccess()
        let input = CGPreflightListenEventAccess()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        let recognition = SFSpeechRecognizer.authorizationStatus()

        if accessibility != ax { accessibility = ax }
        if canPostEvents != post { canPostEvents = post }
        if inputMonitoring != input { inputMonitoring = input }
        if microphone != mic { microphone = mic }
        if speech != recognition { speech = recognition }
    }

    package func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        if !trusted || (!CGPreflightPostEventAccess() && !CGRequestPostEventAccess()) {
            Self.openPrivacyPane("Privacy_Accessibility")
        }
        refresh()
    }

    package func requestInputMonitoring() {
        if !CGRequestListenEventAccess() {
            Self.openPrivacyPane("Privacy_ListenEvent")
        }
        refresh()
    }

    package func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task { _ = await Self.microphoneAllowed() }
        } else {
            Self.openPrivacyPane("Privacy_Microphone")
        }
    }

    package func requestSpeech() {
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            Task { _ = await Self.legacySpeechAllowed() }
        } else {
            Self.openPrivacyPane("Privacy_SpeechRecognition")
        }
    }

    package func openAutomationSettings() { Self.openPrivacyPane("Privacy_Automation") }

    private static func openPrivacyPane(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    // Launch the .app through LaunchServices to diagnose the same identity the interactive app uses.
    static func diagnosticLine() -> String {
        let bundle = Bundle.main.bundleIdentifier ?? "nil"
        return "bundle=\(bundle) path=\(Bundle.main.bundlePath) accessibility=\(AXIsProcessTrusted()) "
            + "post=\(CGPreflightPostEventAccess()) screen=\(CGPreflightScreenCaptureAccess()) inputMonitoring=\(CGPreflightListenEventAccess()) "
            + "mic=\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) speech=\(SFSpeechRecognizer.authorizationStatus().rawValue)"
    }
}
