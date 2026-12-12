#!/bin/bash
# Offline macOS regression check, independent of SwiftPM and installed providers.
set -euo pipefail
cd "$(dirname "$0")/../.."
umask 077
tmp=$(mktemp -d /private/tmp/plaude-code-check.XXXXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
home="$tmp/home"
bin="$home/.local/bin"
mkdir -p "$bin" "$home/.codex/app-server-control" "$home/.gemini/antigravity" "$tmp/work" "$tmp/cache"
for tool in agy codex; do
    printf '#!/bin/sh\necho invoked >> "%s/marker"\nexit 90\n' "$tmp" > "$bin/$tool"
    chmod 700 "$bin/$tool"
done
# Do not invoke a build with a discovery-enabled adapter: on a developer
# machine even an accidental search for absolute system paths is unwelcome.
for adapter in AntigravityACPManager CodexAppServer; do
    grep -Fq 'public static func executableURL() -> URL? { nil }' "Sources/PiKit/$adapter.swift"
done
cat > "$tmp/Check.swift" <<'SWIFT'
import Foundation
@main struct LegacyDisabled {
    static func denied(_ name:String, _ operation: () async throws -> Void) async throws {
        do { try await operation() }
        catch let error as RPCError where error.message.contains("Pi") && error.message.contains(name) { return }
        throw RPCError("Unexpected success for " + name)
    }
    static func main() async {
        do { try await check() }
        catch { print("FAIL:",error); exit(1) }
    }
    static func check() async throws {
        let env = ProcessInfo.processInfo.environment
        let fm = FileManager.default
        let home = env["HOME"]!
        guard fm.currentDirectoryPath == env["FIXTURE_WORK"],
              env["CODEX_HOME"] == home + "/.codex", env["PATH"] == home + "/.local/bin",
              fm.isExecutableFile(atPath: home + "/.local/bin/agy"),
              fm.isExecutableFile(atPath: home + "/.local/bin/codex") else {
            throw RPCError("Fixture HOME or executable isolation failed")
        }
        let key = AntigravityACPKey(profileID:"fixture",botID:"fixture",workspace:fm.currentDirectoryPath)
        let ag = AntigravityACPManager(), codex = CodexAppServer()
        guard AntigravityACPManager.executableURL() == nil, CodexAppServer.executableURL() == nil,
              await !ag.available else { throw RPCError("Legacy discovery is active") }
        try await denied("Antigravity") { _ = try await ag.listSessions(key:key) }
        try await denied("Antigravity") { _ = try await ag.sessionSetup(key:key, restoring:"fixture") }
        try await denied("Antigravity") { _ = try await ag.prompt(key:key,text:"fixture") }
        try await denied("Codex") { _ = try await codex.listModels() }
        try await denied("Codex") { _ = try await codex.listThreads() }
        try await denied("Codex") { _ = try await codex.startThread(cwd:fm.currentDirectoryPath) }
        guard await !codex.usesSharedServer else { throw RPCError("Unexpected daemon connection") }
        await ag.close()
        await codex.shutdown()
    }
}
SWIFT
swiftc -parse-as-library Sources/PiKit/{JSON,CodexApprovalChoice,CodexAppServer,AntigravityPermissionPreset,AntigravityACPManager}.swift "$tmp/Check.swift" -o "$tmp/check"
cd "$tmp/work"
# macOS Foundation may ignore HOME for homeDirectoryForCurrentUser.
# Additionally deny access to user trees, external volumes and all networking.
profile='(version 1)(allow default)(deny file-read* file-write* (subpath "/Users") (subpath "/Volumes"))(deny network*)'
env -i FIXTURE_WORK="$tmp/work" HOME="$home" CFFIXED_USER_HOME="$home" PATH="$bin" TMPDIR="$tmp/cache/" \
    CODEX_HOME="$home/.codex" GEMINI_CLI_HOME="$home/.gemini" PLAUDE_ANTIGRAVITY_BINARY="$bin/agy" \
    CODEX_BINARY="$bin/codex" PLAUDE_CODEX_BINARY="$bin/codex" /usr/bin/sandbox-exec -p "$profile" "$tmp/check"
test ! -e "$tmp/marker"
test -z "$(find "$home/.codex" "$home/.gemini" -type f -print)"
echo "PASS: Pi-only defaults; isolated HOME, 6 rejected legacy calls, no executable launch, daemon session or provider files"
