import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum SessionProjectPath {
    /// Pi/Python persists real paths (including /private/var on macOS).
    /// NSURL can preserve a system alias, so use the same filesystem identity.
    public static func canonical(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        return path.withCString { source in
            guard let resolved = realpath(source,nil) else { return URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath().path }
            defer { free(resolved) }
            return String(cString:resolved)
        }
    }
}

/// Open navigation entries are independent of pinning, archival and execution.
/// Removing a tab never closes the underlying session or cancels its agent.
public struct SessionWorkspace: Codable, Equatable, Sendable {
    public private(set) var members: [String]
    public init(members: [String] = []) { var seen = Set<String>(); self.members = members.filter { !$0.isEmpty && seen.insert($0).inserted } }
    public mutating func open(_ id: String) { if !id.isEmpty && !members.contains(id) { members.append(id) } }
    public mutating func remove(_ id: String) { members.removeAll { $0 == id } }
    public mutating func move(_ id: String, before target: String) {
        guard id != target, members.contains(id), members.contains(target) else { return }
        remove(id); members.insert(id, at: members.firstIndex(of: target)!)
    }
    public mutating func move(_ id: String, to index: Int) {
        guard members.contains(id) else { return }
        remove(id); members.insert(id,at:max(0,min(index,members.count)))
    }
    public func neighbor(removing id: String) -> String? {
        guard let index = members.firstIndex(of: id) else { return nil }
        let remaining = members.filter { $0 != id }
        return remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)]
    }
}
