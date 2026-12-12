#!/usr/bin/env python3
"""Verify LaunchServices launch and graceful quit using only an owned windowless app."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import pwd
import shutil
import signal
import subprocess
import tempfile
import time
import uuid

repo=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--helper',type=Path,default=repo/'.build/debug/NativeDesktopHelper')
parser.add_argument('--report',type=Path,required=True)
args=parser.parse_args()
report={'passed':False,'ownedWindowlessFixtureOnly':True}
apps=Path(pwd.getpwuid(os.getuid()).pw_dir)/'Applications'
apps.mkdir(exist_ok=True)
identity=uuid.uuid4().hex
app=apps/('PlaudeLaunchQA-'+identity+'.app')
app.mkdir(mode=0o700)
pid=None
try:
    with tempfile.TemporaryDirectory(prefix='plaude-launch-qa-') as folder:
        pidfile=Path(folder)/'pid'
        control=Path(folder)/'quit-control'
        receipt=Path(folder)/'quit-receipt'
        executable=app/'Contents/MacOS/LaunchQA';executable.parent.mkdir(parents=True)
        resources=app/'Contents/Resources';resources.mkdir()
        info=dict(CFBundleIdentifier='local.plaude.launch-qa.'+identity,CFBundleExecutable='LaunchQA',CFBundleName='LaunchQA-'+identity,
            CFBundlePackageType='APPL',CFBundleDevelopmentRegion='en',CFBundleLocalizations=['en','zh-Hans'],LSUIElement=True,
            FixturePIDPath=str(pidfile), FixtureQuitControl=str(control), FixtureQuitReceipt=str(receipt))
        (app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
        query='冷态启动验收'+identity
        for locale,name in [('en','LaunchQA-'+identity),('zh-Hans',query)]:
            path=resources/(locale+'.lproj');path.mkdir()
            (path/'InfoPlist.strings').write_text('"CFBundleName" = "'+name+'";\n"CFBundleDisplayName" = "'+name+'";\n',encoding='utf-16')
        subprocess.run(['swiftc','-parse-as-library',str(repo/'Tests/ClawdNativeChecks/ColdAppLaunch.swift'),'-o',str(executable)],check=True,capture_output=True)
        subprocess.run(['codesign','--force','--sign','-',str(app)],check=True,capture_output=True)
        def request(action, **fields):
            started=time.monotonic()
            result=subprocess.run([str(args.helper)],input=json.dumps({'action':action, 'app':query, **fields}),text=True,capture_output=True,timeout=10)
            value=json.loads(result.stdout);value['wallMS']=round((time.monotonic()-started)*1000,1);return value
        resolved=request('resolve');report['coldResolve']=resolved
        assert resolved['ok'] and resolved['data']['path']==str(app),resolved
        assert not pidfile.exists(),'Fixture was launched by a read-only resolve'
        before=request('quit', app=str(app)); report['quitBeforeLaunch']=before
        assert before['ok'] and before['data']['quit_state']=='already_exited' and not pidfile.exists(),before
        try:opened=request('open',capture=True)
        finally:
            if pidfile.exists():pid=int(pidfile.read_text())
        report['open']=opened
        assert opened['ok'] and opened['data'].get('launch_accepted') is True,opened
        assert pid==opened['data']['pid'],'Native launch identity differs from actual process'
        assert opened['data'].get('observation_ready') is False and opened['data'].get('observation_error'),opened
        assert 'window_id' not in opened['data'],'A windowless fixture must not arm input'
        start=opened['data']['process_start']
        for label, target in (('wrongPID',dict(pid=2_147_483_647,process_start=start)),
                              ('wrongBirth',dict(pid=pid,process_start=start-10))):
            rejected=request('quit',**target); report[label]=rejected
            assert not rejected['ok'] and not receipt.exists(),rejected
        control.write_text('refuse')
        pending=request('quit',pid=pid,process_start=start); report['quitRefusedByApp']=pending
        assert pending['ok'] and pending['data']['quit_state']=='quit_pending',pending
        assert pending['data']['pid']==pid and receipt.read_text()=='refuse',pending
        os.kill(pid,0)
        control.write_text('defer')
        quit_result=request('quit',bundle_id=info['CFBundleIdentifier'],pid=pid,process_start=start)
        report['quitAfterNativeConfirmation']=quit_result
        assert quit_result['ok'] and quit_result['data']['quit_state']=='terminated',quit_result
        assert quit_result['data']['bundle_id']==info['CFBundleIdentifier'] and receipt.read_text()=='defer',quit_result
        pid=None
        after=request('quit'); report['quitAfterExit']=after
        assert after['ok'] and after['data']['quit_state']=='already_exited',after
        report['passed']=True
finally:
    if pid is not None:
        observed=subprocess.run(['ps','-p',str(pid),'-o','comm='],text=True,capture_output=True)
        if observed.stdout.strip()==str(app/'Contents/MacOS/LaunchQA'):
            try:os.kill(pid,signal.SIGTERM)
            except ProcessLookupError:pass
    registrar=Path('/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister')
    if registrar.exists():subprocess.run([str(registrar),'-u',str(app)],capture_output=True,timeout=10)
    shutil.rmtree(app)
    report['cleanupVerified']=not app.exists()
    args.report.parent.mkdir(parents=True,exist_ok=True)
    args.report.write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(report,ensure_ascii=False))
