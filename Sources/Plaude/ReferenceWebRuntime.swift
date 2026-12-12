import WebKit

/// Bundled, locked reference renderers use private ephemeral stores. Untrusted
/// file previews retain their separate runtime and storage configuration.
@MainActor enum ReferenceWebRuntime {
    static let dataStore = WKWebsiteDataStore.nonPersistent()
    // Keep navigation/menu rendering responsive while the main transcript or
    // Code renderer parses and lays out its larger source component tree.
    static let navigationDataStore = WKWebsiteDataStore.nonPersistent()
}
