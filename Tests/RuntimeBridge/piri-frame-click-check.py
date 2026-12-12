#!/usr/bin/env python3
"""Live macOS Piri host regression. Opens only a disposable AppKit test window.

Pass the built plaude-native-host. Add --background to exercise foreground transfer. Requires the host's normal Accessibility and Screen Recording permissions. Never targets a user's app.
"""
import json
from pathlib import Path
import plistlib
import re
import select
import subprocess
import sys
import tempfile
import time
import uuid

HOST = (Path(sys.argv[1]) if len(sys.argv) > 1 else
        Path(__file__).resolve().parents[2] / ".build/PiriHost/plaude-native-host").resolve()

FIXTURE = r'''
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect:NSRect(x:120,y:150,width:340,height:320),
                      styleMask:[.titled],backing:.buffered,defer:false)
window.title = "Frame check"
final class Target: NSObject {
    @objc func hit(_ sender:NSButton) {
        window.title = "Tapped " + sender.title
        print(sender.title); fflush(stdout)
    }
}
let target = Target()
for (i, title) in ["Preview","Details","Next","▶ Zoom","Info","Back","View","Index","List"].enumerated() {
    let b = NSButton(title:title,target:target,action:#selector(Target.hit(_:)))
    b.frame = NSRect(x:40,y:12+i*34,width:260,height:30)
    window.contentView!.addSubview(b)
}
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps:true)
let b = window.contentView!.subviews[2]
let center = window.convertToScreen(b.convert(b.bounds, to:nil))
print(getpid(), window.windowNumber, (center.midX-window.frame.minX)/window.frame.width,
      (window.frame.maxY-center.midY)/window.frame.height); fflush(stdout)
let stop = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("stop")
Timer.scheduledTimer(withTimeInterval:0.1,repeats:true) { _ in
    if FileManager.default.fileExists(atPath:stop.path) { NSApp.terminate(nil) }
}
DispatchQueue.main.asyncAfter(deadline:.now()+60) { NSApp.terminate(nil) }
app.run()
'''


def exercise(d, worker):
    owner = str(uuid.uuid4())
    events = d / "events"
    events.touch()
    bundle = "local.plaude.fixture" + uuid.uuid4().hex[:12]
    app = d / "FrameCheck.app"
    binary = app / "Contents/MacOS/FrameCheck"
    binary.parent.mkdir(parents=True)
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier=bundle, CFBundleName="FrameCheck",
        CFBundleExecutable="FrameCheck", CFBundlePackageType="APPL")))
    source = d / "Fixture.swift"
    background = "--background" in sys.argv[2:]
    source.write_text(FIXTURE.replace("app.activate(ignoringOtherApps:true)", "") if background else FIXTURE)
    subprocess.run(["swiftc", source, "-o", binary], check=True)
    subprocess.run(["/usr/bin/open", "-n", *(["-g"] if background else []), "--stdout", events, app], check=True)
    for _ in range(80):
        if events.read_text():
            break
        time.sleep(.1)
    pid, wid, fx, fy = events.read_text().splitlines()[0].split()
    target = dict(app=bundle, window_id=int(wid))
    time.sleep(.6)

    def send(op, **params):
        msg = dict(op=op, id=str(uuid.uuid4()), owner=owner)
        msg.update(params)
        worker.stdin.write(json.dumps(msg) + "\n")
        worker.stdin.flush()
        assert select.select([worker.stdout], [], [], 12)[0], op + " timed out"
        reply = json.loads(worker.stdout.readline())
        assert reply["id"] == msg["id"]
        return reply

    def tool(name, **args):
        reply = send("call", name=name, approved=True, args=args)
        assert reply["ok"], reply.get("error")
        return reply["result"]

    def frame(mode):
        read = tool("desktop_observe", **target, mode=mode)
        assert read["ok"], read["text"][:220]
        assert (read["windowPID"], read["windowID"]) == (int(pid), int(wid))
        token = re.search(r"observation: ([a-fA-F0-9-]+)", read["text"])[1]
        if mode == "ax":
            index = re.search(r"(?m)^\[(\d+)\] [^\n]*Details[^\n]*press", read["text"])
            assert index, read["text"][:300]
            return dict(**target, observation=token, kind="press", element=index[1])
        assert read.get("image"), read["text"][:200]
        width, height = re.search(r"(\d+)×(\d+) 像素", read["text"]).groups()
        return dict(**target, observation=token, kind="click",
                    x=round(int(width)*float(fx)), y=round(int(height)*float(fy)))

    expected = []

    def check(name, args, hit=None):
        result = tool("desktop_action", **args, observe_after=True)
        assert result["ok"] == bool(hit), (name, result["text"][:220])
        if hit:
            expected.append(hit)
            assert result.get("windowID") == int(wid), result["text"][:180]
        time.sleep(.15)
        actual = events.read_text().splitlines()[1:]
        assert actual == expected, (name, actual, expected)
        print("PASS", name, flush=True)

    request = f"帮我在桌面客户端 {bundle} 窗口依次去 Preview、Details、Next 和 Zoom。"
    assert send("begin", request=request)["ok"]
    check("label", dict(**target, kind="press", label="Preview"), "Preview")
    ax = frame("ax")
    check("wrong window", dict(ax, window_id=int(wid)+1))
    check("AX element", frame("ax"), "Details")
    old = frame("vision")
    live = frame("vision")
    assert old["observation"] != live["observation"]
    check("replaced frame", old)
    check("wrong app", dict(frame("vision"), app=bundle+".other"))
    valid = frame("vision")
    assert not send("call", owner=str(uuid.uuid4()), name="desktop_action",
                    approved=True, args=valid)["ok"]
    check("verified coordinates", valid, "Next")
    check("consumed coordinates", valid)
    # A caller requesting both AX and OCR must get a usable frame, not
    # "read_text needs auto". Use the actual OCR row without a screenshot.
    ocr = tool("desktop_observe", **target, mode="ax", read_text=True, include_images=False)
    assert ocr["ok"] and not ocr.get("image"), ocr["text"][:180]
    assert (ocr["windowPID"], ocr["windowID"]) == (int(pid), int(wid))
    line = re.search(r"(?i)\[(\d+),(\d+)\][^\n]*zoom", ocr["text"])
    assert line, ocr["text"][-490:]
    check("AX + OCR, no screenshot, implicit latest frame",
          dict(**target, kind="click", x=int(line[1]), y=int(line[2])), "▶ Zoom")
    assert send("finish")["ok"]
    owner = str(uuid.uuid4())
    assert send("begin", request=request)["ok"]
    check("previous turn", valid)
    assert send("cancel")["ok"]


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="/private/tmp", prefix="plaude-frame-") as tmp:
        folder = Path(tmp)
        env = dict(PATH="/usr/bin:/bin:/usr/sbin:/sbin", HOME=tmp, TMPDIR=tmp+"/", LANG="en_US.UTF-8")
        with subprocess.Popen([HOST, "--plaude-native-host"], cwd=HOST.parent, env=env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as process:
            try:
                exercise(folder, process)
            finally:
                (folder / "stop").touch()
                process.stdin.close()
                try:
                    process.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    process.terminate()
                time.sleep(.3)
