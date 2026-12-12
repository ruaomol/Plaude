#!/usr/bin/env python3
"""Live Ego test for the bundled host. Only a unique disposable task space."""
import json, pathlib, re, select, subprocess, sys, time, uuid

native = pathlib.Path(sys.argv[1]).resolve(strict=True)
cli = pathlib.Path.home()/".local/bin/ego-browser"
worker = subprocess.Popen([native, "--plaude-native-host"], cwd=native.parent,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
owner = str(uuid.uuid4())
def dispatch(op, **kwargs):
    wire = dict(id=str(uuid.uuid4()), owner=owner, op=op, **kwargs)
    worker.stdin.write(json.dumps(wire) + "\n")
    worker.stdin.flush()
    return wire["id"]

def request(op, **kwargs):
    request_id = dispatch(op, **kwargs)
    assert select.select([worker.stdout], [], [], 70)[0], "host timeout"
    reply = json.loads(worker.stdout.readline())
    assert reply["ok"] and reply["id"] == request_id, reply
    return reply["result"]

def browser(action, **kwargs):
    return request("call", name="ego_browser", approved=True, args=dict(action=action, **kwargs))

def check(result, marker):
    assert result["ok"] and marker in result["text"], result["text"][:550]

def ego(source):
    return subprocess.check_output([cli, "nodejs", "-e", source], text=True, stderr=subprocess.STDOUT, timeout=15)

try:
    request("begin", request="浏览器打开示例页面，看看里面有什么，不要发送任何内容。")
    opened = browser("open", url="https://example.com/")
    check(opened, "https://example.com/")
    # Turn only our own freshly-created page into a local non-submitting form.
    sid = ego(f"""
    const entry = (await listTaskSpaces()).find(s => s.name === "Plaude 网页助手 {owner[:8].upper()}");
    if (entry?.ownership !== 'agent') throw Error("fixture space missing");
    const task = await taskSpace(entry.id);
    const page = task.page("p1");
    if (await page.url() !== "https://example.com/") throw Error("unexpected target");
    await page.evaluate(() => {{
      document.documentElement.translate = false;
      document.body.innerHTML = '<main><input id="test" aria-label="QA2049"><button id="apply" type="button">B75</button><p id="result">Ready</p></main>';
      const input = document.querySelector('#test');
      input.onkeydown = e => {{ if (e.key === 'Enter') document.querySelector('#result').textContent = 'E73-' + input.value; }};
      document.querySelector('#apply').onclick = () => document.querySelector('#result').textContent = 'A74-' + input.value;
    }});
    console.log("FIXTURE=" + entry.id);
    """)
    space = int(re.search(r"FIXTURE=(\d+)", sid)[1])
    check(browser("snapshot"), "QA2049")
    check(browser("fill", selector="#test", text="Plaude42"), "Plaude42")
    check(browser("press", selector="#test", key="Enter"), "E73-Plaude42")
    request("finish")
    owner = str(uuid.uuid4())
    assert "Ego" in request("begin", request="点一下刚才那个按钮")["context"]
    assert not browser("click", selector="@1")["ok"]
    snapshot = browser("snapshot")
    check(snapshot, "E73-Plaude42")
    row = next(line for line in snapshot["text"].splitlines() if "B75" in line and "ref=" in line)
    selector = "@" + re.search(r"ref=(\d+)", row)[1]
    check(browser("click", selector=selector), "A74-Plaude42")
    # The selector does not exist on our fixture. Interrupt the actual SDK wait
    # before its timeout. A stale reply must never be assigned to a later RPC.
    dispatch("call", name="ego_browser", approved=True, args={"action":"click","selector":"#does-not-exist"})
    assert not select.select([worker.stdout], [], [], .12)[0], "Expected an in-flight browser action"
    started = time.monotonic()
    request("cancel")
    elapsed = time.monotonic() - started
    assert elapsed < 2, elapsed
    print(f"PASS: cancel acknowledged during an outstanding click in {elapsed*1000:.1f} ms")
    owner = str(uuid.uuid4())
    request("begin", request="看一下刚才的结果，然后关掉这个窗口")
    check(browser("snapshot"), "A74-Plaude42")
    if "--hangup" in sys.argv:
        # PiriNativeHost.stop() signals the host even when the Pi turn is idle.
        request("finish")
        worker.terminate()
        worker.stdin.close()
        worker.wait(timeout=30)
    else:
        check(browser("close"), "关闭")
        assert not browser("snapshot")["ok"]
        request("finish")
    assert "GONE=true" in ego(f"console.log('GONE=' + !(await listTaskSpaces()).some(s => s.id === {space}));")
    print("PASS: live Ego fill, Enter, cross-turn @ref button, interruption, verified cleanup", flush=True)
finally:
    worker.stdin.close()
    worker.wait(timeout=30)
