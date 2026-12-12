#!/usr/bin/env python3
"""Real Pi RPC, a disposable offline model, and the shipped Piri host. No real accounts."""
import argparse, json, os, pathlib, select, subprocess, tempfile, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

parser = argparse.ArgumentParser()
parser.add_argument("pi", type=pathlib.Path)
parser.add_argument("bridge", type=pathlib.Path)
parser.add_argument("worker", type=pathlib.Path)
args = parser.parse_args()
pi, bridge, worker = (x.resolve(strict=True) for x in (args.pi,args.bridge,args.worker))
piri = ["desktop_app","desktop_observe","desktop_action","local_files","ego_browser","media_playback"]
bot = ["bot_voice_work","bot_voice_control_work","bot_voice_end_call"]
catalog = subprocess.check_output([worker,"--plaude-catalog"],timeout=10).decode()

def send(proc,row):
    proc.stdin.write((json.dumps(row,ensure_ascii=False)+"\n").encode())
    proc.stdin.flush()

class Reader:
    def __init__(self,proc):
        self.proc=proc
        self.buf=b""
    def next(self,timeout=30):
        deadline=time.monotonic()+timeout
        while b"\n" not in self.buf:
            left=deadline-time.monotonic()
            if left<=0 or not select.select([self.proc.stdout],[],[],left)[0]:
                raise TimeoutError("Pi/native JSONL timeout")
            packet=os.read(self.proc.stdout.fileno(),65536)
            if not packet: raise EOFError(self.proc.poll())
            self.buf+=packet
        line,self.buf=self.buf.split(b"\n",1)
        return json.loads(line)

def cleanup(proc):
    if proc.poll() is not None: return
    proc.terminate()
    try: proc.communicate(timeout=4)
    except subprocess.TimeoutExpired: proc.kill();proc.communicate()

with tempfile.TemporaryDirectory(prefix="plaude-all-calls-",dir="/tmp") as tmp:
    tmp=pathlib.Path(tmp)
    file=tmp/"voice-proof.txt"
    marker="PIRI SAME-SURFACE RECEIPT"
    file.write_text(marker)
    requests=[]
    expected="local_files"
    class Model(BaseHTTPRequestHandler):
        def log_message(self,*_):pass
        def do_POST(self):
            request=json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            called=any(m.get("role")=="tool" for m in request["messages"])
            names={t["function"]["name"] for t in request.get("tools",[])}
            requests.append((called,names))
            if called and ending:
                assert "ending_after_reply" in json.dumps(request["messages"][-1])
            self.send_response(200);self.send_header("Content-Type","text/event-stream");self.end_headers()
            def put(delta=None,reason=None):
                wire={"id":"fixture","object":"chat.completion.chunk","created":1,"model":"proof",
                      "choices":[{"index":0,"delta":delta or {},"finish_reason":reason}]}
                self.wfile.write(("data: "+json.dumps(wire)+"\n\n").encode())
            if called:
                put({"content":"Verified tool receipt."});put(reason="stop")
            else:
                payload={"action":"read_text","path":str(file)} if expected=="local_files" else {"reason":"farewell"} if ending else {}
                put({"role":"assistant","tool_calls":[{"index":0,"id":"voice-proof","type":"function",
                    "function":{"name":expected,"arguments":json.dumps(payload)}}]})
                put(reason="tool_calls")
            self.wfile.write(b"data: [DONE]\n\n")
    server=ThreadingHTTPServer(("127.0.0.1",0),Model)
    threading.Thread(target=server.serve_forever,daemon=True).start()
    try:
        for surface,expected in [("little-c","local_files"),("duet","local_files"),("bot","local_files"),("bot-handoff","bot_voice_work"),
                                 ("little-c-ending","end_voice_call"),("duet-ending","end_voice_call"),
                                 ("bot-ending","bot_voice_end_call")]:
            ending=surface.endswith("-ending")
            requests.clear()
            bot_surface=surface.startswith("bot")
            directory=tmp/surface;directory.mkdir()
            agent=directory/"agent";agent.mkdir()
            entry={"providers":{"fixture":{"baseUrl":f"http://127.0.0.1:{server.server_port}/v1","apiKey":"offline",
                     "api":"openai-completions","models":[{"id":"proof","name":"Offline proof","input":["text"],
                     "reasoning":False,"contextWindow":16384,"maxTokens":8192}]}}}
            (agent/"models.json").write_text(json.dumps(entry))
            env=dict(PATH="/usr/bin:/bin:/usr/sbin:/sbin",HOME=str(directory),CFFIXED_USER_HOME=str(directory),
                     PI_CODING_AGENT_DIR=str(agent),PIRI_TOOLS=catalog,PLAUDE_PIRI_NATIVE="1")
            context=[str(pi),"--mode","rpc","--provider","fixture","--model","proof","--no-session",
                     "-e",str(bridge/"piri-native-tools.mjs"),"-e",str(bridge/"plaude-policy.mjs")]
            if surface.startswith("little-c"):env["PLAUDE_LITTLE_C"]="1"
            if bot_surface:
                env["PLAUDE_BOT_VOICE"]="1"
                context+=["-e",str(bridge/"plaude-bot-voice.mjs"),"--no-context-files","--no-extensions","--no-mcp",
                          "--no-skills","--no-builtin-tools","--tools",",".join(sorted(piri+bot))]
            owner=str(uuid.uuid4())
            request="我这就上飞机了，咱们改天再聊。" if ending else "请交给当前组协作整理这段文字" if expected.startswith("bot_") else "读取明确指定的文件 "+str(file)
            model=subprocess.Popen(context,stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=env,cwd=directory)
            host=subprocess.Popen([worker,"--plaude-native-host"],stdin=subprocess.PIPE,stdout=subprocess.PIPE,env=env,cwd=worker.parent)
            read=Reader(model); native=Reader(host)
            def h(op,**extra):
                send(host,dict(id=op,op=op,owner=owner,**extra))
                reply=native.next()
                assert reply["ok"],reply
                return reply["result"]
            try:
                h("begin",request=request)
                send(model,dict(id="state",type="get_state"))
                started_session=None
                while True:
                    event=read.next()
                    if event.get("type")=="extension_ui_request" and event.get("statusKey")=="plaude-policy-v1":
                        started_session=event["statusText"]
                    if event.get("id")=="state":
                        assert event["success"],event
                        sid=event["data"]["sessionId"]
                        assert sid==started_session,(sid,started_session)
                        break
                send(model,dict(id="prompt",type="prompt",message=request))
                proof=False; started=None
                for _ in range(100):
                    event=read.next()
                    title=event.get("title","")
                    if title=="plaude-policy-v1:"+sid:
                        value="daily_voice:call"
                    elif title=="plaude-call-desktop-v1:"+sid:
                        value=owner
                    elif event.get("type")=="tool_execution_start":
                        started=event
                        continue
                    elif title.startswith("plaude-call-ending-v1:"):
                        assert ending and started and started["toolName"]==expected,started
                        assert started["args"]=={"reason":"farewell"},started
                        assert json.loads(title.split(":",1)[1])=={"toolCallID":started["toolCallId"],"reason":"farewell"}
                        value="accepted"
                        proof=True
                    elif title.startswith("oregairu-native-tool:"):
                        payload=json.loads(title.split(":",1)[1])
                        assert payload["name"]==expected
                        value=json.dumps(h("call",approved=True,**payload),ensure_ascii=False)
                        assert marker in value,value
                        proof=True
                    elif title.startswith("plaude-bot-voice-v1:"):
                        assert bot_surface and expected=="bot_voice_work" and json.loads(title.split(":",1)[1])=={"name":expected,"args":{}}
                        value=json.dumps(dict(ok=True,state="accepted",text="synthetic host delegation receipt"))
                        proof=True
                    elif event.get("type")=="agent_end":
                        break
                    elif event.get("type")=="extension_ui_request":
                        assert event.get("method") not in ("confirm","select"),event
                        continue
                    else: continue
                    send(model,dict(type="extension_ui_response",id=event["id"],value=value))
                assert proof and len(requests)==2, (surface,proof,requests)
                assert "ego_browser" in requests[0][1],requests
                if bot_surface: assert requests[0][1]==set(piri+bot),requests
                else: assert "end_voice_call" in requests[0][1] and "bot_voice_end_call" not in requests[0][1],requests
                h("finish")
                print(f"PASS {surface}: {'real native file receipt' if expected=='local_files' else 'Pi call tool RPC with fixture host response'}; Ego registered")
            finally:
                cleanup(model);cleanup(host)
    finally:
        server.shutdown();server.server_close()
