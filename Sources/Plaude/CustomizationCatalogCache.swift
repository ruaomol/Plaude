import Foundation
import PiKit

/// Read-only results belong to the app, so closing a page does not throw away
/// its catalog. Native installation and admission never pass through this cache.
@MainActor final class CustomizationCatalogCache {
    typealias Loader = @Sendable (String, [String: JSON], TimeInterval) async throws -> JSON
    private struct Entry { let value: JSON; let at: Date; let profile: String }
    private struct Worker { let id: UUID; let profile: String; let task: Task<JSON, Error> }
    private struct Failure { let error: Error; let at: Date; let profile: String }
    private var failures: [String: Failure] = [:]
    private var entries: [String: Entry] = [:]
    private var workers: [String: Worker] = [:]
    private let loader: Loader
    init(loader: @escaping Loader = { operation, fields, timeout in
        try await DesktopBridge.call(operation, fields: fields, timeout: timeout)
    }) { self.loader = loader }
    private func key(_ operation: String, _ fields: [String: JSON], _ revision: Int) -> String {
        var fields = fields; fields.removeValue(forKey: "cachedOnly")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return operation + ":" + String(revision) + ":" + String(decoding: (try? encoder.encode(JSON.object(fields))) ?? Data(), as: UTF8.self)
    }
    func cached(_ operation: String, fields: [String: JSON], revision: Int = 0, maxAge: TimeInterval = 60) -> JSON? {
        guard let entry = entries[key(operation, fields, revision)], Date().timeIntervalSince(entry.at) < maxAge else { return nil }
        return entry.value
    }
    func value(_ operation: String, fields: [String: JSON], revision: Int = 0, maxAge: TimeInterval = 60,
               force: Bool = false, timeout: TimeInterval = 12) async throws -> JSON {
        if !force, let value = cached(operation, fields: fields, revision: revision, maxAge: maxAge) { return value }
        let cacheKey = key(operation, fields, revision)
        let flightKey = cacheKey + (fields["cachedOnly"] == .bool(false) ? ":live" : ":local")
        if let failed = failures[flightKey], Date().timeIntervalSince(failed.at) < 30 { throw failed.error }
        let worker: Worker
        if let running = workers[flightKey] { worker = running }
        else {
            let load = loader
            worker = Worker(id: UUID(), profile: fields["profile"]?.string ?? "default",
                            task: Task { try await load(operation, fields, timeout) })
            workers[flightKey] = worker
        }
        do {
            let value = try await worker.task.value
            if workers[flightKey]?.id == worker.id {
                workers[flightKey] = nil; failures[flightKey] = nil
                entries[cacheKey] = Entry(value: value, at: Date(), profile: worker.profile)
                if entries.count > 96, let oldest = entries.min(by: { $0.value.at < $1.value.at }) { entries[oldest.key] = nil }
            }
            return value
        } catch {
            if workers[flightKey]?.id == worker.id {
                workers[flightKey] = nil
                if fields["cachedOnly"] == .bool(false) { failures[flightKey] = Failure(error: error, at: Date(), profile: worker.profile) }
            }
            throw error
        }
    }
    /// Each Pi search page and MCP cursor is a separate server response.
    func refresh(_ operation: String, fields: [String: JSON], revision: Int = 0, force: Bool = false, timeout: TimeInterval = 25) async throws -> JSON {
        var online = fields
        online["cachedOnly"] = .bool(false)
        if !force, let recent = cached(operation, fields: online, revision: revision, maxAge: 30), recent["refreshNeeded"] != .bool(true) { return recent }
        return try await value(operation, fields: online, revision: revision, force: true, timeout: timeout)
    }
    func allowRetry(profile: String) { failures = failures.filter { $0.value.profile != profile } }
    func invalidate(profile: String) {
        allowRetry(profile: profile)
        entries = entries.filter { $0.value.profile != profile }
        for (key, worker) in workers where worker.profile == profile {
            workers[key] = nil; worker.task.cancel()
        }
    }
}
