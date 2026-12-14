import Foundation

@main struct PiCommunityCatalogChecks {
    static func main() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let seed = root.appendingPathComponent("Resources/RuntimeBridge/PiCommunityCatalog/catalog-v1.json")
        let cache = fm.temporaryDirectory.appendingPathComponent("plaude-community-" + UUID().uuidString + "/catalog.json")
        defer { try? fm.removeItem(at: cache.deletingLastPathComponent()) }
        let (offline, source) = try PiCommunityCatalog.load(seed: seed, cache: cache)
        if case .cached = source { fatalError("Expected seed on first use") }
        precondition(offline.total > 5000)
        precondition(offline.packages.allSatisfy { $0.description.isEmpty })
        let selected = offline.packages.first { $0.types.contains(.skill) }!
        let exact = offline.results(query: " " + selected.name.uppercased() + " ", kind: .skill, page: 1)
        precondition(exact.rows.first?.name == selected.name)
        precondition(exact.rows.allSatisfy { $0.types.contains(.skill) })
        let first = offline.results(query: "", kind: nil, page: 1)
        let second = offline.results(query: "", kind: nil, page: 2)
        precondition(first.rows.count == 24 && second.rows.count == 24 && first.totalPages > 1)
        precondition(Set(first.rows.map(\.id)).isDisjoint(with: second.rows.map(\.id)))
        precondition(offline.results(query: "doesnotexist-asdfghjkl-99999999", kind: nil, page: 555).rows.isEmpty)
        let unsafe = ["../shell", "package?q=evil", "package#foo", "test\\tool", "a%2fb", "@scope/..", "a\n", "é", "-hidden"]
        precondition(unsafe.allSatisfy { !PiCommunityCatalog.validName($0) })
        precondition(selected.npmURL?.host == "www.npmjs.com")

        func fixture(_ name: String, date: String = "2026-12-13T01:39:03.315Z", description: String = "Test only",
                     source: String = "https://pi.dev/packages") throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "schemaVersion": 1, "source": source, "generatedAt": date, "total": 1, "packages": [[
                    "name": name, "description": description, "author": "fixture", "types": ["skill"],
                    "downloads": 10, "updatedAt": 0, "source": "https://evil.invalid/ignored"
                ]]
            ])
        }
        for broken in [
            try fixture("test?redirect=evil"),
            try fixture("test", description: "glyph\u{202E}evil"),
            try fixture("test", source: "https://evil.invalid/"),
            try fixture("test", date: "2099-01-01T00:00:00.000Z"),
            Data(repeating: 0, count: 4_194_305)
        ] {
            precondition((try? PiCommunityCatalog.decode(broken)) == nil)
        }
        let valid = try fixture("@fixture/known", description: "First line\nFamily emoji: 👩‍👧.")
        let scoped = try PiCommunityCatalog.accept(valid, atLeast: offline.date, cache: cache)
        precondition(scoped.packages.first?.displayDescription == "First line Family emoji: 👩‍👧.")
        precondition(scoped.packages.first?.npmURL?.absoluteString == "https://www.npmjs.com/package/@fixture/known")
        let older = try fixture("older", date: "2026-12-12T00:00:00.000Z")
        precondition((try? PiCommunityCatalog.accept(older, atLeast: offline.date, cache: cache)) == nil)
        let sameBytes = try Data(contentsOf: cache)
        precondition(sameBytes == valid)
        let (_, cachedOrigin) = try PiCommunityCatalog.load(seed: seed, cache: cache)
        if case .bundled = cachedOrigin { fatalError("Expected cached snapshot") }
        try "not JSON".write(to: cache, atomically: true, encoding: .utf8)
        let (restored, restoredSource) = try PiCommunityCatalog.load(seed: seed, cache: cache)
        precondition(restored.total == offline.total)
        if case .cached = restoredSource { fatalError("Invalid cache must not hide bundled data") }
        let (unversioned, recovered) = try PiCommunityCatalog.choose(seed: try Data(contentsOf: seed), cached: older)
        precondition(unversioned.total == offline.total)
        if case .cached = recovered { fatalError("Downgrade cache must not hide newer seed") }

        print("PASS production catalog model: pinned offline snapshot, exact search, filter, deterministic pagination, bounded validation, npm link derivation, atomic write, downgrade and corrupt cache fallback")
        if CommandLine.arguments.contains("--live-refresh") {
            let remote = try await PiCommunityCatalog.refresh(atLeast: offline.date, cache: cache)
            precondition(remote.total > 5000 && remote.packages.contains { !$0.description.isEmpty })
            print("PASS production manual HTTPS refresh: validated \(remote.total) metadata entries; no package downloaded")
        }
    }
}
