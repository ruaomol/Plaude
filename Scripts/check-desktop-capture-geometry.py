#!/usr/bin/env python3
"""Capture/click an owned window with a real stream and an external child.

The red target's screen position is independently reported by AppKit. No model,
microphone, user app or system sharing picker is used.
"""
import argparse
import base64
import io
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time

from PIL import Image

repo=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--helper',type=Path,default=repo/'.build/debug/NativeDesktopHelper')
parser.add_argument('--compare',type=Path)
parser.add_argument('--report',type=Path,required=True)
args=parser.parse_args()
args.report.parent.mkdir(parents=True,exist_ok=True)

def wait_for(read,accept):
    deadline=time.monotonic()+8
    while time.monotonic()<deadline:
        try:
            value=read()
            if accept(value):return value
        except (OSError,ValueError):pass
        time.sleep(.03)
    raise RuntimeError('Owned geometry fixture did not become ready')

with tempfile.TemporaryDirectory(prefix='plaude-geometry-') as folder:
    folder=Path(folder);app=folder/'GeometryFixture.app';exe=app/'Contents/MacOS/GeometryFixture'
    exe.parent.mkdir(parents=True)
    (app/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleName='GeometryFixture',CFBundleExecutable=exe.name,CFBundleIdentifier='local.plaude.geometry-fixture',CFBundlePackageType='APPL')))
    subprocess.run(['swiftc','-parse-as-library',str(repo/'Tests/ClawdNativeChecks/DesktopCaptureGeometry.swift'),'-o',str(exe)],check=True,capture_output=True)
    subprocess.run(['codesign','--force','--sign','-',str(app)],check=True,capture_output=True)
    process=subprocess.Popen([str(exe),str(folder)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    def state():return json.loads((folder/'state.json').read_text())
    try:
        own=wait_for(state,lambda s:s['streaming'])
        def run(helper,**request):
            completed=subprocess.run([str(helper.resolve())],input=json.dumps(dict(app=str(app),pid=own['pid'],window_id=own['window_id'],**request)),capture_output=True,text=True,timeout=12)
            value=json.loads(completed.stdout)
            if not value.get('ok'):raise RuntimeError(value)
            return value['data']
        report={}
        for label,helper in [('before',args.compare),('after',args.helper)]:
            if helper is None:continue
            # Launching a test process does not guarantee it keeps foreground
            # ownership. Follow the production focus -> capture -> input path;
            # never weaken the helper's foreground/geometry dispatch guard.
            focused=run(helper,action='activate')
            if not focused.get('foreground'):
                raise RuntimeError({'fixtureNotForeground':focused})
            data=run(helper,action='capture');image=data.pop('image');raw=base64.b64decode(image.pop('data'))
            args.report.with_name(args.report.stem+'-'+label+'.jpg').write_bytes(raw)
            im=Image.open(io.BytesIO(raw)).convert('RGB')
            red=[(x,y) for y in range(im.height) for x in range(im.width) if (lambda c:c[0]>180 and c[1]<75 and c[2]<75)(im.getpixel((x,y)))]
            assert red,'Target missing from real capture'
            px=sum(x for x,y in red)/len(red)+.5;py=sum(y for x,y in red)/len(red)+.5
            b=data['bounds'];mapped=[b['x']+px*b['width']/im.width,b['y']+py*b['height']/im.height]
            marker=state()['marker'];error=[round(mapped[i]-marker[i],2) for i in range(2)]
            # Computing the red centroid can take several frames. Re-acquire
            # only our fixture and require the same bounds before the click.
            focused=run(helper,action='activate')
            if not focused.get('foreground') or focused.get('bounds')!=b:
                raise RuntimeError("Fixture focus or geometry changed after capture")
            # The OS can report the process as frontmost before AppKit receives
            # key focus. Wait for a fresh fixture heartbeat, not a blind second click.
            report[label]=dict(native=data,image=image,marker=marker,imagePoint=[px,py],mapped=mapped,errorPoints=error,actualHit=False)
            phase='waiting for key window'
            try:
                heartbeat=state()['heartbeat']
                ready=wait_for(state,lambda s:s['heartbeat']>heartbeat and s['active'] and s['key'] and s['targetVisible'] and s['marker']==marker)
                hits=ready['hits']
                phase='dispatching'
                run(helper,action='keyboard',kind='type',text='',point=mapped,expected_bounds=b)
                phase='waiting for actual hit'
                delivered=wait_for(state,lambda s:s["hits"]>hits)
                report[label]['actualHit']=delivered["hits"]==hits+1
            except RuntimeError:
                report[label].update(failedPhase=phase,lastFixtureState=state())
                report["passed"]=False
                args.report.write_text(json.dumps(report,indent=2)+'\n')
                raise
        report['passed']=all(abs(v)<2 for v in report['after']['errorPoints']) and report['after']['actualHit']
        args.report.write_text(json.dumps(report,indent=2)+'\n')
        print(json.dumps(report))
        if not report['passed']:raise SystemExit(1)
    finally:
        process.terminate()
        try:process.wait(timeout=3)
        except subprocess.TimeoutExpired:process.kill();process.wait()
