#!/usr/bin/env python3
"""Verify Pi records an original Piri tool result using an offline loopback model."""
import argparse,json,os,pathlib,select,subprocess,tempfile,threading,time,uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

p=argparse.ArgumentParser()
for name in ("pi","host","extension"):p.add_argument(name,type=pathlib.Path)
a=p.parse_args()
pi,host,extension=(getattr(a,name).resolve(strict=True) for name in ("pi","host","extension"))
catalog=subprocess.check_output([str(host),"--plaude-catalog"],timeout=12).decode()
with tempfile.TemporaryDirectory(prefix="plaude-piri-record-",dir="/tmp") as temp:
    temp=pathlib.Path(temp)
    file=temp/"piri-record-fixture.txt"
    marker="PIRI RECORDED NATIVE FIXTURE"
    file.write_text(marker)
    args={"action":"read_text","path":str(file)}
    completions=[]
    class Model(BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_POST(self):
            req=json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            assert self.path=="/v1/chat/completions"
            has_tool=any(m.get("role")=="tool" for m in req["messages"])
            completions.append(has_tool)
            self.send_response(200);self.send_header("Content-Type","text/event-stream");self.end_headers()
            def send(delta=None,reason=None):
                obj={"id":"offline-fixture","object":"chat.completion.chunk","created":1,"model":"proof","choices":[{"index":0,"delta":delta or {},"finish_reason":reason}]}
                self.wfile.write(("data: "+json.dumps(obj)+"\n\n").encode())
            if not has_tool:
                send({"role":"assistant","tool_calls":[{"index":0,"id":"call_piri_fixture","type":"function","function":{"name":"local_files","arguments":json.dumps(args)}}]})
                send(reason="tool_calls")
            else:
                send({"content":"Piri native receipt received."});send(reason="stop")
            self.wfile.write(b"data: [DONE]\n\n")
    server=ThreadingHTTPServer(("127.0.0.1",0),Model)
    thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
    agent=temp/"agent";agent.mkdir()
    (agent/"models.json").write_text(json.dumps({"providers":{"fixture":{"baseUrl":f"http://127.0.0.1:{server.server_port}/v1","apiKey":"synthetic","api":"openai-completions","models":[{"id":"proof","name":"Offline Pi proof","input":["text"],"reasoning":False,"contextWindow":16384,"maxTokens":8192}]}}}))
    sessions=temp/"sessions";sessions.mkdir()
    env={"PATH":"/usr/bin:/bin:/usr/sbin:/sbin","HOME":str(temp),"CFFIXED_USER_HOME":str(temp),
         "PI_CODING_AGENT_DIR":str(agent),"PIRI_TOOLS":catalog,"PLAUDE_PIRI_NATIVE":"1"}
    runtime=subprocess.Popen([str(pi),"--mode","rpc","--provider","fixture","--model","proof",
                               "--session-dir",str(sessions),"-e",str(extension)],cwd=temp,env=env,
                               stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    native=subprocess.Popen([str(host),"--plaude-native-host"],cwd=temp,env=env,
                            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    owner=str(uuid.uuid4())
    def send(proc,value):
        proc.stdin.write((json.dumps(value,ensure_ascii=False)+"\n").encode());proc.stdin.flush()
    def events(proc,timeout=15):
        deadline=time.monotonic()+timeout;buffer=b""
        while time.monotonic()<deadline:
            readable,_,_=select.select([proc.stdout],[],[],max(0,deadline-time.monotonic()))
            if not readable:break
            chunk=os.read(proc.stdout.fileno(),65536)
            if not chunk:break
            buffer+=chunk
            while b"\n" in buffer:
                line,buffer=buffer.split(b"\n",1)
                try:yield json.loads(line)
                except ValueError:continue
        raise RuntimeError("Timed out waiting for offline Pi/Piri event")
    def worker(op,**kwargs):
        req=dict(id=str(uuid.uuid4()),op=op,owner=owner,**kwargs);send(native,req)
        for row in events(native):
            if row.get("id")==req["id"]:
                assert row["ok"],row
                return row["result"]
    try:
        phrase="读取明确指定的本机文件 "+str(file)
        worker("begin",request=phrase)
        send(runtime,{"id":"check","type":"get_state"})
        for row in events(runtime):
            if row.get("id")=="check":
                assert row.get("success"),row
                break
        send(runtime,{"id":"prompt","type":"prompt","message":phrase})
        for row in events(runtime):
            if row.get("method")=="input" and row.get("title","").startswith("oregairu-native-tool:"):
                call=json.loads(row["title"].split(":",1)[1])
                assert call=={"name":"local_files","args":args},call
                value=worker("call",approved=True,**call)
                assert value.get("ok") and marker in value["text"],value
                send(runtime,{"type":"extension_ui_response","id":row["id"],"value":json.dumps(value,ensure_ascii=False)})
            elif row.get("type")=="agent_end":
                break
            elif row.get("success") is False:
                raise RuntimeError(row.get("error"))
        assert completions==[False,True],completions
        timeline=[json.loads(line) for entry in sessions.rglob("*.jsonl") for line in entry.read_text().splitlines()]
        receipts=[r["message"] for r in timeline if r.get("type")=="message" and r["message"].get("role")=="toolResult"]
        assert any(r.get("toolName")=="local_files" and marker in json.dumps(r.get("content"),ensure_ascii=False) for r in receipts),receipts
        worker("finish")
        print("PASS: live Pi tool lifecycle saved the actual Piri Swift file receipt to the session JSONL (offline fixture only)")
    finally:
        for proc in (runtime,native):
            if proc.poll() is None:proc.terminate()
            try:proc.communicate(timeout=3)
            except subprocess.TimeoutExpired:
                proc.kill();proc.communicate()
        server.shutdown();server.server_close()
