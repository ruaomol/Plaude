#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
TMP="$(mktemp -d /tmp/plaude-piri-host-test.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/worker" <<'PY'
#!/usr/bin/python3
import json,sys
owner=None
for line in sys.stdin:
    req=json.loads(line); op=req.get("op"); i=req["id"]
    reply={"id":i,"ok":True,"result":{}}
    if op=="begin":
        assert req["request"]=="打开桌面的阅读材料"
        owner=req["owner"]; reply["result"]["context"]="requestedSurface=desktop_app"
    elif op=="call":
        assert owner==req["owner"] and req["approved"] is True
        assert req["name"]=="local_files" and req["args"]=={"action":"open","path":"sample.pdf"}
        reply["result"]={"ok":True,"text":"已打开 sample.pdf","frame":"replaced","windowPID":12,"windowID":44,"completedTurnReply":"材料已打开"}
    elif op=="finish":
        assert owner==req["owner"]
        owner=None
    print(json.dumps(reply,ensure_ascii=False),flush=True)
PY
chmod 700 "$TMP/worker"
cat >"$TMP/Test.swift" <<'SWIFT'
import Foundation
enum DesktopBridge {
    static let resources = URL(fileURLWithPath: "/dev/null")
}
@main struct NativeHostTest {
    @MainActor static func main() async throws {
        let host=PiriNativeHost(executable: URL(fileURLWithPath:CommandLine.arguments[1]))
        defer { host.stop() }
        let owner=UUID()
        let result=try await host.begin(owner:owner,userRequest:"打开桌面的阅读材料")
        precondition(result == "requestedSurface=desktop_app")
        let args:JSON = .object(["action":.string("open"),"path":.string("sample.pdf")])
        do {
            _ = try await host.call(owner:UUID(),name:"local_files",args:args,approved:true)
            fatalError("cross-turn request escaped")
        } catch {}
        do {
            _ = try await host.call(owner:owner,name:"bash",args:args,approved:true)
            fatalError("unknown tool escaped")
        } catch {}
        let receipt=try await host.call(owner:owner,name:"local_files",args:args,approved:true)
        precondition(receipt["ok"] == .bool(true))
        precondition(receipt["desktopWindow"]["windowID"] == .number(44))
        precondition(receipt["frame"] == .string("replaced"))
        precondition(receipt["completedTurnReply"] == .string("材料已打开"))
        host.finish(owner:owner,aborted:false)
        do {
            _ = try await host.call(owner:owner,name:"local_files",args:args,approved:true)
            fatalError("finished turn still accepted actions")
        } catch {}
        print("PASS: raw user text, original turn context, local_files and original receipts, stale/unsupported requests rejected")
    }
}
SWIFT
swiftc -swift-version 5 -parse-as-library Sources/PiKit/JSON.swift Sources/PiKit/PiriNativeHost.swift "$TMP/Test.swift" -o "$TMP/test"
"$TMP/test" "$TMP/worker"
