#!/usr/bin/env python3
"""Drive the actual AppStore and Pi with an offline streaming model. No real mic/account."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json, pathlib, re, subprocess, sys, tempfile, threading, time, uuid

root = pathlib.Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix="plaude-duplex-", dir="/tmp") as directory:
    path = pathlib.Path(directory)
    document = path / "fixture.txt"
    secret = uuid.uuid4().hex
    document.write_text(secret)
    class Provider(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            messages = body["messages"]
            user = next(item for item in reversed(messages) if item["role"] == "user")
            match = re.search(r"proof-(\w+)", json.dumps(user))
            label = match[1] if match else "unrelated"
            tools = {t["function"]["name"] for t in body.get("tools", [])}
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            def send(delta=None, reason=None):
                packet = {"id":"offline","object":"chat.completion.chunk","created":1,"model":"proof",
                          "choices":[{"index":0,"delta":delta or {},"finish_reason":reason}]}
                self.wfile.write(("data: " + json.dumps(packet) + "\n\n").encode())
                self.wfile.flush()
            ending = "bot_voice_end_call" if label in {"botVoice","holdBot","endBot"} else "end_voice_call"
            if label in {"hold","little","duetText","botText","afterDuet","activeCode"}:
                assert not tools.intersection({"bot_voice_end_call", "end_voice_call"}), (label, tools)
            elif match:
                assert tools.intersection({"bot_voice_end_call", "end_voice_call"}) == {ending}, (label, tools)
            if label == "activeCode":
                (path/label).touch()
                for _ in range(300):
                    if (path/"releaseCode").exists(): break
                    time.sleep(.02)
                send({"content":"完成了。"}); send(reason="stop")
            elif label == "quote":
                (path/label).touch()
                send({"content":"可以说 goodbye。"}); send(reason="stop")
            elif label.startswith("end"):
                if messages[-1]["role"] == "tool":
                    assert "ending_after_reply" in json.dumps(messages[-1]), messages[-1]
                    (path/label).touch()
                    send({"content":"好，回头聊。"}); send(reason="stop")
                else:
                    send({"role":"assistant","tool_calls":[{"index":0,"id":"test_"+label,"type":"function",
                          "function":{"name":ending,"arguments":json.dumps({"reason":"farewell"})}}]})
                    send(reason="tool_calls")
            elif not match:
                send({"content":"OK"}); send(reason="stop")
            elif messages[-1]["role"] != "tool":
                required = {"desktop_action","desktop_observe","desktop_app","local_files","ego_browser","media_playback"}
                assert required <= tools, (label, required - tools)
                if label in ("holdBot", "botVoice"):
                    assert "bot_voice_work" in tools and "bash" not in tools
                send({"role":"assistant","tool_calls":[{"index":0,"id":"test_"+label,"type":"function",
                      "function":{"name":"local_files","arguments":json.dumps({"action":"read_text","path":str(document)})}}]})
                send(reason="tool_calls")
            else:
                ok = secret in json.dumps(messages[-1])
                print(label, "receipt", ok, flush=True)
                if ok:
                    (path/label).touch()
                if ok and label.startswith("hold"):
                    try:
                        for _ in range(300):
                            self.wfile.write(b": keepalive\n\n"); self.wfile.flush()
                            time.sleep(.05)
                    except (BrokenPipeError, ConnectionResetError):
                        (path/("interrupted-"+label)).touch()
                        return
                send({"content": ("receipt-" if ok else "failed-") + label}); send(reason="stop")
            self.wfile.write(b"data: [DONE]\n\n")
    server = ThreadingHTTPServer(("127.0.0.1",0),Provider)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
        subprocess.run([sys.executable,"Scripts/check-clawd-probe.py","CallNativeDuplex",str(server.server_port),directory],
                       cwd=root,check=True,timeout=900)
        for name in ("hold","interrupted-hold","little","duetText","interrupted-holdDuet","duetVoice","botText","interrupted-holdBot","botVoice","quote","endBot","endDuet","afterDuet","endChat","endCode","endSteer"):
            assert (path/name).is_file(),name
    finally:
        server.shutdown()
