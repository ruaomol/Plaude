#!/usr/bin/env python3
"""Persistent Piri host smoke test. Only a temporary, uniquely named AppKit fixture."""
import json,os,pathlib,plistlib,subprocess,tempfile,uuid,time,select,sys
P=pathlib.Path
root=P(__file__).resolve().parents[2]
host=P(sys.argv[1]).resolve() if len(sys.argv)>1 else root/'.build/PiriHost/plaude-native-host'
catalog=json.loads(subprocess.check_output([host,'--plaude-catalog']))
assert len(catalog)==6 and all(t['label'] for t in catalog)
with tempfile.TemporaryDirectory(dir='/private/tmp',prefix='plaude-piri-') as td:
    d=P(td)
    bundle='local.plaude.fx'+uuid.uuid4().hex[:12]
    app=d/'PlaudeHostFixture.app'
    bin=app/'Contents/MacOS/Fixture'
    bin.parent.mkdir(parents=True)
    (app/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bundle,CFBundleName='PlaudeHostFixture',CFBundleExecutable='Fixture',CFBundlePackageType='APPL')))
    fixture=d/'Fixture.swift'
    fixture.write_text('''
import AppKit
let app=NSApplication.shared
app.setActivationPolicy(.regular)
let window=NSWindow(contentRect:NSRect(x:100,y:110,width:270,height:430),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
window.title="PlaudeHostFixture"
final class Counter:NSObject {
    @objc func increment(_ sender:NSButton) { print("hit",sender.tag);fflush(stdout) }
}
let counter=Counter()
for i in 0..<10 {
    let button=NSButton(title:"Fixture action \\(i)",target:counter,action:#selector(Counter.increment(_:)))
    button.tag=i;button.frame=NSRect(x:32,y:12+i*35,width:196,height:30)
    window.contentView!.addSubview(button)
}
let field=NSTextField(frame:NSRect(x:20,y:380,width:220,height:28))
field.setAccessibilityLabel("QA-Test-Input")
window.contentView!.addSubview(field)
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps:true)
print(getpid(),window.windowNumber);fflush(stdout)
let stop=Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("stop")
Timer.scheduledTimer(withTimeInterval:0.1,repeats:true){ _ in
 if FileManager.default.fileExists(atPath:stop.path) { NSApp.terminate(nil) }
}
DispatchQueue.main.asyncAfter(deadline:.now()+25){NSApp.terminate(nil)}
app.run()
''')
    subprocess.run(['swiftc',fixture,'-o',bin],check=True)
    events=d/'events'
    events.touch()
    note=d/'FixtureNote.txt'
    note.write_text("synthetic document")
    env=dict(PATH='/usr/bin:/bin:/usr/sbin:/sbin',HOME=str(d),TMPDIR=td+'/',LANG='en_US.UTF-8')
    proc=subprocess.Popen([host,'--plaude-native-host'],cwd=host.parent,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
    owner=str(uuid.uuid4())
    def send(op,**kwargs):
        msg=dict(op=op,id=str(uuid.uuid4()),owner=owner);msg.update(kwargs)
        proc.stdin.write(json.dumps(msg)+'\n');proc.stdin.flush()
        assert select.select([proc.stdout],[],[],10)[0],op+' timeout'
        reply=json.loads(proc.stdout.readline())
        assert reply['id']==msg['id']
        return reply
    def rpc(op,**kwargs):
        reply=send(op,**kwargs)
        assert reply['ok'],reply
        return reply['result']
    def call(name,approved=True,**args):return rpc('call',name=name,args=args,approved=approved)
    try:
        subprocess.run(['/usr/bin/open','-n','--stdout',str(events),app],check=True)
        for _ in range(80):
            if events.read_text():break
            time.sleep(.1)
        pid,wid=map(int,events.read_text().splitlines()[0].split())
        time.sleep(.65)
        context=rpc('begin',request='在桌面客户端 '+bundle+' 窗口点击 Fixture action 2')
        print("begin",context)
        assert 'requestedSurface=desktop_app' in context['context']
        assert not send("call",name="shell",args={})["ok"]
        assert not call('desktop_action',kind='click',label='Send',app=bundle)['ok']
        assert not call('desktop_action',kind='press',label='Fixture action 2',app=bundle,approved=False)['ok']
        target=dict(app=bundle,window_id=wid)
        read=call('desktop_observe',**target,mode='ax')
        print('observe',read['ok'],read.get('frame'),read['text'][:180])
        assert read['ok'] and read.get('windowPID')==pid and read.get('windowID')==wid
        result=call('desktop_action',**target,kind='press',label='Fixture action 2')
        print("action",result["ok"],result["text"][:120])
        time.sleep(.2)
        assert result['ok'] and events.read_text().splitlines()[1:]==['hit 2']
        image=call('desktop_observe',**target,mode='vision')
        print('vision',image['ok'],len(image.get('image','')),image['text'][:128])
        assert image["ok"] and image.get("image") and image["windowPID"]==pid
        moved=call("desktop_app", action="move", x=144, y=132, **target)
        assert moved["ok"],moved["text"][:240]
        resized=call("desktop_app", action="resize", width=332, height=496, **target)
        assert resized["ok"],resized["text"][:240]
        filled=call("desktop_action",kind="set_text",label="QA-Test-Input",text="TestValue71",**target)
        assert filled["ok"],filled["text"][:240]
        readback=call("desktop_observe", **target, mode="ax")
        assert "TestValue71" in readback["text"],readback["text"][:300]
        print("PASS: same window move, resize, set_text and actual AX value")
        rpc('finish')
        assert not send('call',name='desktop_observe',args=target)['ok']
        owner=str(uuid.uuid4())
        rpc('begin',request='读取 '+str(note))
        assert not call('local_files',action='trash',path=str(note))['ok']
        received=call('local_files',action='read_text',path=str(note))
        print("file",received['ok'])
        assert received['ok'] and 'synthetic document' in received['text']
        rpc('cancel')
        assert not send('call',name='local_files',args={})['ok']
        print('PASS real Piri toolbox and catalog; session, exact label, image, file and rejection checks')
    finally:
        (d/'stop').touch();proc.stdin.close()
        try:proc.wait(timeout=2)
        except subprocess.TimeoutExpired:proc.terminate()
        time.sleep(.3)

