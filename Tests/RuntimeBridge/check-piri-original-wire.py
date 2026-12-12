#!/usr/bin/env python3
"""Exercise real Pi -> integrated Piri JS -> real Piri Swift file receipt; no model."""
import argparse, json, os, pathlib, select, subprocess, tempfile, time, uuid

p=argparse.ArgumentParser()
p.add_argument("pi",type=pathlib.Path)
p.add_argument("host",type=pathlib.Path)
p.add_argument("extension",type=pathlib.Path)
args=p.parse_args()
pi,host,extension=(x.resolve(strict=True) for x in (args.pi,args.host,args.extension))
catalog=subprocess.check_output([str(host),"--plaude-catalog"],timeout=14)
names={"desktop_app","desktop_observe","desktop_action","local_files","ego_browser","media_playback"}
assert {t["name"] for t in json.loads(catalog)} == names

def exchange(program,packet):
    program.stdin.write((json.dumps(packet,ensure_ascii=False)+"\n").encode())
    program.stdin.flush()

def lines(program,timeout=12):
    deadline=time.monotonic()+timeout
    buffer=b""
    while time.monotonic()<deadline:
        readable,_,_=select.select([program.stdout],[],[],max(0,deadline-time.monotonic()))
        if not readable: break
        chunk=os.read(program.stdout.fileno(),65536)
        if not chunk: break
        buffer+=chunk
        while b"\n" in buffer:
            line,buffer=buffer.split(b"\n",1)
            try: yield json.loads(line)
            except ValueError: continue
    raise RuntimeError("Timed out awaiting a Piri/Pi receipt")

with tempfile.TemporaryDirectory(prefix="plaude-original-piri-probe-",dir="/tmp") as tmp:
    tmp=pathlib.Path(tmp)
    file=tmp/"sample.txt"
    marker="PLA UDE-ISOLATED-PIRI-RECEIPT"
    file.write_text(marker+"\n")
    fixture=tmp/"probe.mjs"
    fixture.write_text("""
import original from %s;
export default pi => {
  const registered = new Map();
  original(new Proxy(pi, {
    get(target,prop) {
      if (prop === "registerTool") return tool => {
        registered.set(tool.name,tool);
        return target.registerTool(tool);
      };
      const value=target[prop];
      return typeof value==="function" ? value.bind(target) : value;
    }
  }));
  pi.registerCommand("piri-native-proof", {
    description:"Run one genuine tool dispatch without generating a model turn",
    async handler(_,ctx) {
      const receipt=await registered.get("local_files").execute("proof",{action:"read_text",path:%s},undefined,undefined,ctx);
      process.stdout.write(JSON.stringify({piriProof:receipt.content[0]?.text,piriProofError:receipt.isError})+"\\n");
    }
  });
};
""" % (json.dumps(extension.as_uri()),json.dumps(str(file))))
    agents=tmp/"agent"
    env={"PATH":"/usr/bin:/bin:/usr/sbin:/sbin","HOME":str(tmp),"CFFIXED_USER_HOME":str(tmp),
         "PI_CODING_AGENT_DIR":str(agents),"PIRI_TOOLS":catalog.decode(),"PLAUDE_PIRI_NATIVE":"1"}
    engine=subprocess.Popen([str(pi),"--mode","rpc","-e",str(fixture)],cwd=tmp,env=env,
                            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    native=subprocess.Popen([str(host),"--plaude-native-host"],cwd=tmp,env=env,
                            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
    owner=str(uuid.uuid4())
    def native_request(op,**fields):
        command=dict(id=str(uuid.uuid4()),op=op,owner=owner,**fields)
        exchange(native,command)
        for row in lines(native):
            if row.get("id")==command["id"]:
                assert row.get("ok") is True,row
                return row["result"]
    try:
        native_request("begin",request="请读取这个明确指定的本机文本："+str(file))
        exchange(engine,{"id":"catalog","type":"get_commands"})
        for row in lines(engine):
            if row.get("id")=="catalog":
                assert row.get("success") and any(x.get("name")=="piri-native-proof" for x in row["data"]["commands"]),row
                break
        exchange(engine,{"id":"turn","type":"prompt","message":"/piri-native-proof"})
        for row in lines(engine):
            if row.get("method")=="input" and row.get("title","").startswith("oregairu-native-tool:"):
                call=json.loads(row["title"].split(":",1)[1])
                assert call=={"name":"local_files","args":{"action":"read_text","path":str(file)}},call
                result=native_request("call",approved=True,**call)
                assert result.get("ok") and marker in result["text"],result
                exchange(engine,{"type":"extension_ui_response","id":row["id"],"value":json.dumps(result,ensure_ascii=False)})
            if "piriProof" in row:
                assert not row.get("piriProofError") and marker in row["piriProof"],row
                native_request("finish")
                print("PASS: real Pi → original Piri extension UI request → original Swift DesktopToolbox file read → real Pi receipt")
                break
    finally:
        for program in (engine,native):
            if program.poll() is None: program.terminate()
            try: program.communicate(timeout=3)
            except subprocess.TimeoutExpired:
                program.kill(); program.communicate()
