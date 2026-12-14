"""Standalone macOS probe, with no shared SwiftPM cache, Pi, or user data."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class PublicModelTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which('swiftc'), 'requires Swift')
    def test_no_implicit_models_or_environment(self):
        source = Path(__file__).resolve().parents[2] / 'Sources' / 'PiKit'
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            kit = root / 'Sources' / 'PiKit'
            kit.mkdir(parents=True)
            (root / 'Resources').mkdir()
            (root / 'Resources' / 'PublicEdition.json').write_text('{}')
            for name in ('JSON.swift', 'PiRuntime.swift', 'PlaudeEdition.swift', 'PiEndpointCatalog.swift'):
                shutil.copyfile(source / name, kit / name)
            # Never open even the real public preference suite from the fixture.
            edition = kit / 'PlaudeEdition.swift'
            edition.write_text(edition.read_text().replace('app.plaude.community', 'app.plaude.test.' + root.name))
            main = root / 'main.swift'
            main.write_text(r'''
import Foundation
let fm = FileManager.default
let tmp = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL.path
precondition(PlaudeEdition.isPublic)
precondition(PiRuntime.supportRoot.path == tmp + "/Library/Application Support/Plaude Community")
try PiRuntime.prepareDirectories()
precondition(tryEmpty(PiRuntime.agentDirectory))
func tryEmpty(_ dir: URL) -> Bool { (try? fm.contentsOfDirectory(atPath: dir.path)) == [] }
let env = PiRuntime.environment(inheriting: ["API_KEY":"canary", "NODE_PATH":"canary", "HTTPS_PROXY":"canary",
                                              "PI_CODING_AGENT_DIR":"canary", "HOME":"canary"])
precondition(!env.values.contains("canary"))
precondition(env["PI_CODING_AGENT_DIR"] == PiRuntime.agentDirectory.path)
precondition(env["HOME"] == PiRuntime.userHome.path)
precondition(PiRuntime.explicitModelIDs.isEmpty)
func fakePi(_ url: URL, body: String) throws {
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(("#!/bin/sh\n" + body + "\n").utf8).write(to: url)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
}
for (index, suffix) in ["pi", "bin/pi", "node_modules/.bin/pi"].enumerated() {
    let folder = URL(fileURLWithPath: tmp).appendingPathComponent("sample \(index)")
    let file = folder.appendingPathComponent(suffix)
    try fakePi(file, body: """
        test "$1" = "--version" || exit 1
        test "$HOME" = "\(PiRuntime.userHome.path)" || exit 2
        test "$PI_CODING_AGENT_DIR" = "\(PiRuntime.agentDirectory.path)" || exit 3
        test . -ef "$HOME" || exit 4
        test -z "$API_KEY" || exit 5
        echo 1.6.1
        """)
    let verified = try PiRuntime.probePublicPi(folder)
    precondition(verified.version == "1.6.1")
    let selected = verified.path
    let direct = try PiRuntime.checkPublicPi(file)
    precondition(selected == file.path && direct == selected)
    PiRuntime.rememberPublicPi(selected)
    precondition(PiRuntime.executable == selected)
    PiRuntime.rememberPublicPi(nil)
    precondition(PiRuntime.selectedPublicPi == nil)
}
let invalid = URL(fileURLWithPath: tmp).appendingPathComponent("bad")
try fakePi(invalid, body: "echo not-a-version")
do { _ = try PiRuntime.checkPublicPi(invalid); fatalError("invalid version accepted") } catch is RPCError {}
try fakePi(invalid, body: "exec /bin/sleep 5")
do { _ = try PiRuntime.checkPublicPi(invalid, timeout: 0.1); fatalError("timeout accepted") } catch is RPCError {}
let catalog = PiRuntime.agentDirectory.appendingPathComponent("models.json")
try Data(#"{"providers":{"demo":{"models":[{"id":"one"}]},"empty":{},"unknown":{"models":[{"id":"two"}]}}}"#.utf8).write(to: catalog)
precondition(PiRuntime.explicitModelIDs == ["demo:one"])
let first = try PiEndpointCatalog.add(format: .chat, address: "https://example.test/v1/chat/completions/", model: "one", apiKey: "test-only")
let same = try PiEndpointCatalog.add(format: .chat, address: "https://example.test/v1", model: "one", apiKey: "test-only")
let second = try PiEndpointCatalog.add(format: .chat, address: "https://example.test/v1", model: "other/two", apiKey: "test-only")
let different = try PiEndpointCatalog.add(format: .responses, address: "https://example.test/v1/responses", model: "one", apiKey: "test-only")
let other = try PiEndpointCatalog.add(format: .messages, address: "https://another.test/v1/messages", model: "alpha", apiKey: "test-only")
let local = try PiEndpointCatalog.add(format: .chat, address: "http://localhost:7654/v1", model: "test:small", apiKey: "")
precondition(first == same && first != different)
precondition(PiRuntime.explicitModelIDs == ["demo:one", first, second, different, other, local])
let saved = try Data(contentsOf: catalog)
let providers = try JSONDecoder().decode(JSON.self, from: saved)["providers"]
precondition(providers["custom-example.test"]["models"].array.count == 2)
precondition(providers["custom-example.test"]["baseUrl"].string == "https://example.test/v1")
precondition(providers["custom-another.test"]["baseUrl"].string == "https://another.test")
precondition(providers["custom-example.test-2"]["api"].string == "openai-responses")
let attrs = try fm.attributesOfItem(atPath: catalog.path)
precondition((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
func reject(_ url: String, _ key: String) throws {
    do { _ = try PiEndpointCatalog.add(format: .chat, address: url, model: "test", apiKey: key)
         fatalError("Invalid entry accepted") }
    catch let err as RPCError { precondition(!err.message.contains("test-only")) }
}
try reject("http://example.test", "test-only")
try reject("https://user@example.test", "test-only")
try reject("https://example.test?key=test-only", "test-only")
try reject("https://example.test", "!test-only")
try reject("https://example.test/v1/responses", "test-only")
let stillSaved = try Data(contentsOf: catalog)
precondition(saved == stillSaved)
// Change only the advertised input types, without duplicating the ID or
// dropping manual fields, then reject a stale deletion from an older screen.
let before = PiEndpointCatalog.listCustomModels()
precondition(before.count == 5 && !before.contains { $0.provider == "demo" })
let old = before.first { $0.id == first }!
let updated = try PiEndpointCatalog.add(format: .chat, address: old.baseURL, model: old.model,
                                        apiKey: "test-only", supportsImages: true)
precondition(updated == first)
let refreshed = PiEndpointCatalog.listCustomModels()
precondition(refreshed.count == before.count && refreshed.first { $0.id == first }?.supportsImages == true)
do { try PiEndpointCatalog.remove(old); fatalError("stale removal accepted") } catch is RPCError {}
try PiEndpointCatalog.remove(refreshed.first { $0.id == first }!)
precondition(!PiRuntime.explicitModelIDs.contains(first) && PiRuntime.explicitModelIDs.contains(second))
try Data(#"{"providers":{"custom-a.test":{"api":"openai-completions","baseUrl":"https://a.test","apiKey":"fixture","headers":{"x-sample":"ok"},"models":[{"id":"one","name":"Kept","contextWindow":2048}]}}}"#.utf8).write(to: catalog)
_ = try PiEndpointCatalog.add(format: .chat, address: "https://a.test", model: "one", apiKey: "fixture", supportsImages: false)
let manual = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: catalog))["providers"]["custom-a.test"]
precondition(manual["models"].array.first?["contextWindow"].integer == 2048)
precondition(manual["models"].array.first?["input"].array == [.string("text")])
try PiEndpointCatalog.remove(PiEndpointCatalog.listCustomModels().first!)
let retained = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: catalog))["providers"]["custom-a.test"]
precondition(retained["headers"]["x-sample"].string == "ok" && retained["models"].array.isEmpty)
let malformed = Data("{broken".utf8)
try malformed.write(to: catalog)
try reject("https://example.test", "test-only")
let preserved = try Data(contentsOf: catalog)
precondition(preserved == malformed)
try saved.write(to: catalog)
try fm.moveItem(at: catalog, to: PiRuntime.home.appendingPathComponent("other"))
try fm.createSymbolicLink(at: catalog, withDestinationURL: PiRuntime.home.appendingPathComponent("other"))
precondition(PiRuntime.explicitModelIDs.isEmpty)
try reject("https://another.test", "test-only")
do { try PiRuntime.prepareDirectories(); fatalError("symlink accepted") } catch is RPCError {}
''')
            binary = root / 'probe'
            subprocess.run(['swiftc', '-module-cache-path', str(root / 'modules'),
                            *map(str, kit.glob('*.swift')), str(main), '-o', str(binary)], check=True)
            subprocess.run([str(binary), str(root)], check=True,
                           env={'API_KEY': 'canary', 'HOME': str(root), 'CFFIXED_USER_HOME': str(root), 'TMPDIR': str(root)})


if __name__ == '__main__':
    unittest.main()
