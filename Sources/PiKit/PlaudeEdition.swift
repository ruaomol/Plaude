import Foundation

/// No environment variable can turn a packaged public build back into the
/// private edition. A malformed marker also errs toward isolated data.
public enum PlaudeEdition {
    /// Source-tree fallbacks are only used by development builds and tests.
    public static let resourceRoot: URL = {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.bundleURL.appendingPathComponent("Contents", isDirectory: true)
        }
        #if DEBUG || !SWIFT_PACKAGE
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        #else
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        #endif
    }()

    #if DEBUG
    // cfprefsd can share a named suite even when HOME and CFFIXED_USER_HOME
    // are disposable. Test executables must not read or write a live selection.
    public static let publicBundleIdentifier: String = {
        if Bundle.main.bundleURL.pathExtension != "app",
           let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
           URL(fileURLWithPath: home).lastPathComponent.hasPrefix("plaude-probe-"),
           URL(fileURLWithPath: home).resolvingSymlinksInPath().path ==
             FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path {
            return "app.plaude.test." + UUID().uuidString
        }
        return "app.plaude.community"
    }()
    #else
    public static let publicBundleIdentifier = "app.plaude.community"
    #endif
    public static let marker = "PublicEdition.json"

    public static func hasPublicMarker(in resources: URL) -> Bool {
        FileManager.default.fileExists(atPath: resources.appendingPathComponent(marker).path)
    }

    public static let isPublic: Bool = {
        let bundle = Bundle.main
        if bundle.bundleURL.pathExtension == "app" {
            return bundle.bundleIdentifier == publicBundleIdentifier
                || (bundle.resourceURL.map(hasPublicMarker(in:)) ?? false)
        }
        return true
    }()
}
