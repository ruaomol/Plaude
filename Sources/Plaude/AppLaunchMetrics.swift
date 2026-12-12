import Foundation
import OSLog

enum AppLaunchMetrics {
    enum Phase: String {
        case processEntry
        case launchPresented
        case workspaceMounted
        case workspaceAvailable
        case launchSettled
        case backendPreparing
        case runtimeResolved
        case bridgeInstalled
        case backendReady
        case modelSettingsLoaded
        case historyLoaded
        case backendFailed
    }

    private static let origin = ProcessInfo.processInfo.systemUptime
    private static let logger = Logger(subsystem: "local.plaude", category: "startup")
    private static let lock = NSLock()
    private static var recorded = Set<Phase>()

    static func mark(_ phase: Phase) {
        guard lock.withLock({ recorded.insert(phase).inserted }) else { return }
        let milliseconds = Int((ProcessInfo.processInfo.systemUptime - origin) * 1000)
        logger.notice("phase=\(phase.rawValue, privacy: .public) elapsedMS=\(milliseconds, privacy: .public)")
    }
}
