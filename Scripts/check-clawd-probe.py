#!/usr/bin/env python3
"""Run one integration fixture against the production macOS application."""
from pathlib import Path
from contextlib import contextmanager
import errno,time,plistlib
import os,platform,subprocess,sys,uuid,tempfile,shutil
from plaude_probe_link import plaude_probe_dependencies

@contextmanager
def probe_home():
    home = tempfile.mkdtemp(prefix='plaude-probe-')
    try:
        yield home
    finally:
        # A closing Pi library worker can recreate library.lock while the
        # temporary home is being removed. Retry only a nonempty directory.
        for attempt in range(6):
            try:
                shutil.rmtree(home)
                break
            except OSError as error:
                if error.errno != errno.ENOTEMPTY or attempt == 5:
                    raise
                time.sleep(0.05 * (attempt + 1))

root=Path(__file__).resolve().parents[1]
fixture=root/'Tests/ClawdNativeChecks'/f'{sys.argv[1]}.swift'
assert fixture.is_file()
subprocess.run(['swift','build','-c','debug','--product','Plaude'],cwd=root,check=True)
products=Path(subprocess.check_output(['swift','build','-c','debug','--show-bin-path'],cwd=root,text=True).strip())
modules=list((root/'.build').glob('**/Debug/Plaude-p.build/Objects-normal/*/Plaude.swiftmodule'));assert len(modules)==1
objects=[str(p) for p in modules[0].parent.glob('*.o') if p.name!='PlaudeApp.o' and (root/'Sources/Plaude'/(p.stem+'.swift')).is_file()]
# Keep the executable name short so native window lookup sees the same name.
out=root/'.build'/('clawd-'+uuid.uuid4().hex[:12])
bundle_scratch = None
if fixture.stem == 'PermissionDropdown':
    # The approval WebView resolves production resources from Bundle.main.
    # This test hosts a fully transparent offscreen panel without activating it.
    bundle_scratch = tempfile.TemporaryDirectory(prefix='permission-fixture-', dir=root/'.build')
    contents = Path(bundle_scratch.name)/'PermissionFixture.app'/'Contents'
    out = contents/'MacOS'/'PermissionFixture'
    out.parent.mkdir(parents=True)
    resources = contents/'Resources'
    resources.mkdir()
    for folder in ('ChatSurface', 'ChatReference'):
        (resources/folder).symlink_to(root/'.build'/folder, target_is_directory=True)
    (contents/'Info.plist').write_bytes(plistlib.dumps({
        'CFBundleIdentifier': 'local.plaude.permission-fixture', 'CFBundleName': 'Permission Fixture',
        'CFBundleExecutable': out.name, 'CFBundlePackageType': 'APPL', 'LSUIElement': True,
    }))
try:
    subprocess.run(['swiftc','-parse-as-library','-target',platform.machine()+'-apple-macos14.0','-I',str(modules[0].parent),'-I',str(products),str(fixture),*objects,*plaude_probe_dependencies(products),'-o',str(out)],cwd=root,check=True)
    env = dict(os.environ, PLAUDE_CLAWD_SILENT_TESTS='1')
    with probe_home() as home:
        if fixture.stem in ('PiSessionIntegration', 'CallNativeDuplex', 'DotMode', 'DotConversations', 'CuetDuet', 'CuetBackgroundDuet', 'CuetPreferences', 'WorkspaceCall', 'WorkspaceArtwork', 'ConversationSendMotion'):
            installed = Path.home()/'Library/Application Support/Plaude/Runtime/bin/pi'
            env.update(CFFIXED_USER_HOME=str(Path(home).resolve()), PLAUDE_PI_EXECUTABLE=env.get('PLAUDE_PI_EXECUTABLE') or (str(installed) if installed.is_file() else shutil.which('pi') or ''))
        elif fixture.stem in ('ExternalSelectionToolbar', 'CallUIQuiescence', 'CallSelectionMonitor', 'ComposerCallAction', 'DuetChannelAction', 'DuetNotices', 'DuetDocument', 'DuetHeaderPopup', 'PublicSetup', 'ModelConfiguration', 'FailedCallDismissal', 'ScreenShareSynchronization', 'CompanionIntegration'):
            env.update(CFFIXED_USER_HOME=str(Path(home).resolve()))
        subprocess.run([sys.executable,str(root/'Scripts/with-renderer-build-lock.py'),'--shared','--',str(out),*sys.argv[2:]],cwd=root,env=env,check=True)
finally:
    out.unlink(missing_ok=True)
    if bundle_scratch is not None:
        bundle_scratch.cleanup()
