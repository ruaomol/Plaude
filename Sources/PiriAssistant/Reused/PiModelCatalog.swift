import os
import PiKit
import Foundation

struct PiModelOption: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let provider: String
    let name: String
    let providerName: String
    let supportsImages: Bool
}

struct PiModelCatalog: Codable, Equatable, Sendable {
    let models: [PiModelOption]
    let chatModel: String?
    let callModel: String?
    let mistralProxy: URL?

    private static let current = OSAllocatedUnfairLock(initialState: PiModelCatalog(
        models: [], chatModel: nil, callModel: nil, mistralProxy: nil))

    static func install(_ catalog: Self) { current.withLock { $0 = catalog } }
    static func load() -> Self { current.withLock { $0 } }
}

/// The immutable launch snapshot is read on the Pi connection and settings queues.
struct PlaudePiLaunch: Sendable {
    var executable: String
    var directory: URL
    static let current = OSAllocatedUnfairLock(initialState: PlaudePiLaunch(
        executable: PiKit.PiRuntime.executable, directory: PiKit.PiRuntime.workspace))
}
