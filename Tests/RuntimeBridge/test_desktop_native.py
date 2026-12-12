"""Real LaunchServices resolution plus the shipped helper integrity boundary."""
import hashlib
import json
import os
import plistlib
import pwd
from pathlib import Path
import subprocess
import tempfile
import unittest
import uuid

root = Path(__file__).resolve().parents[2]
bridge = root / "dist/Plaude.app" / "Contents/Resources/RuntimeBridge"
helper = root / ".build/PiriHost/NativeDesktopHelper"


class NativeDesktopHelperTests(unittest.TestCase):
    @unittest.skipUnless(bridge.is_dir(), "Build the release app to verify the installed runtime")
    def test_shipped_helper_and_host_are_the_built_sources(self):
        manifest = json.loads((bridge/"piri-native.SOURCE.json").read_text())
        self.assertEqual(manifest["source"], "Runtime/PiriNative")
        shipped = {"NativeDesktopHelper", "plaude-native-host", "piri-native-tools.json", "piri-native-tools.mjs"}
        self.assertEqual(set(manifest["sha256"]), shipped)
        for name in shipped:
            payload = (bridge/name).read_bytes()
            self.assertEqual(hashlib.sha256(payload).hexdigest(), manifest["sha256"][name])
            source = root/"Resources/RuntimeBridge" if name.endswith(".mjs") else helper.parent
            self.assertEqual(hashlib.sha256((source/name).read_bytes()).hexdigest(), manifest["sha256"][name])
        catalog = subprocess.check_output([bridge/"plaude-native-host", "--plaude-catalog"])
        self.assertEqual(catalog, (bridge/"piri-native-tools.json").read_bytes())
        for retired in ("native-desktop", "orb-computer.mjs", "orb-computer.SOURCE.json"):
            self.assertFalse((bridge/retired).exists())
            self.assertFalse((bridge.parent/"ChatSurface"/retired).exists())

    def resolve(self, *, environment=None, **fields):
        result=subprocess.run([str(helper)],input=json.dumps(dict(action='resolve',**fields)),capture_output=True,text=True,timeout=10,env=environment)
        return json.loads(result.stdout)

    def cold_multilingual_app(self, *, chinese=None):
        """An installed-shaped bundle that is never launched or registered.

        NSHomeDirectory uses the OS account's home on macOS, independently of
        Pi' process HOME. Only our UUID directory is removed at cleanup.
        """
        applications=Path(pwd.getpwuid(os.getuid()).pw_dir)/'Applications'
        applications.mkdir(exist_ok=True)
        owned=tempfile.TemporaryDirectory(prefix='ClaudexResolverQA-',suffix='.app',dir=applications)
        self.addCleanup(owned.cleanup)
        app=Path(owned.name);token=uuid.uuid4().hex[:12]
        english='ClaudexResolverFixture'+token
        chinese=chinese or '星谱'+token+'助手'
        japanese='星譜'+token+'アシスタント'
        executable=app/'Contents/MacOS'/english
        executable.parent.mkdir(parents=True)
        # Bundle.executableURL must identify a real executable, but no test
        # invokes it: every native request below is strictly action=resolve.
        executable.write_text('#!/bin/sh\nexit 97\n');executable.chmod(0o700)
        info=dict(CFBundleIdentifier='local.claudex.resolver.fixture.'+token,
                  CFBundleName=english,CFBundleExecutable=english,
                  CFBundlePackageType='APPL',CFBundleVersion='1',
                  CFBundleDevelopmentRegion='en',CFBundleLocalizations=['en','zh-Hans','ja'])
        (app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
        for locale,name in [('en',english),('zh-Hans',chinese),('ja',japanese)]:
            localized=app/'Contents/Resources'/(locale+'.lproj')/'InfoPlist.strings'
            localized.parent.mkdir(parents=True)
            localized.write_text('"CFBundleDisplayName" = "'+name+'";\n"CFBundleName" = "'+name+'";\n',encoding='utf-16')
        return dict(path=app,english=english,chinese=chinese,short=chinese.removesuffix('助手'),japanese=japanese)

    def test_cold_installed_multilingual_names_and_short_name_resolve_without_a_process(self):
        fixture=self.cold_multilingual_app()
        for name in [str(fixture['path']),fixture['english'],fixture['chinese'],fixture['short'],fixture['japanese']]:
            with self.subTest(name=name):
                result=self.resolve(app=name)
                self.assertTrue(result['ok'],result)
                self.assertEqual(Path(result['data']['path']).resolve(),fixture['path'].resolve())

    def test_music_category_comes_from_the_resolved_bundle_without_launching_it(self):
        fixture=self.cold_multilingual_app()
        info=fixture['path']/'Contents/Info.plist'
        data=plistlib.loads(info.read_bytes());data['LSApplicationCategoryType']='public.app-category.music'
        info.write_bytes(plistlib.dumps(data))
        result=self.resolve(app=fixture['chinese'])
        self.assertTrue(result['ok']);self.assertEqual(result['data']['category'],'public.app-category.music')
        self.assertEqual(Path(result['data']['path']).resolve(),fixture['path'].resolve())

    def test_cold_localized_names_resolve_with_english_language_and_isolated_home(self):
        fixture=self.cold_multilingual_app()
        with tempfile.TemporaryDirectory(prefix='claudex-resolver-home-') as isolated:
            environment=dict(os.environ,HOME=isolated,LANG='en_US.UTF-8',LC_ALL='en_US.UTF-8')
            for name in [fixture['chinese'],fixture['short'],fixture['japanese'],fixture['english']]:
                with self.subTest(name=name):
                    result=self.resolve(app=name,environment=environment)
                    self.assertTrue(result['ok'],result)
                    self.assertEqual(Path(result['data']['path']).resolve(),fixture['path'].resolve())

    def test_cold_duplicate_localized_names_are_rejected_as_ambiguous(self):
        first=self.cold_multilingual_app()
        second=self.cold_multilingual_app(chinese=first['chinese'])
        self.assertNotEqual(first['path'],second['path'])
        for name in [first['chinese'],first['short']]:
            with self.subTest(name=name):
                result=self.resolve(app=name)
                self.assertFalse(result['ok'],result)
                self.assertIn('Ambiguous application name',result['error'])
        # An exact bundle path remains actionable even if display names match.
        exact=self.resolve(app=str(second['path']))
        self.assertTrue(exact['ok'],exact)
        self.assertEqual(Path(exact['data']['path']).resolve(),second['path'].resolve())

    def test_explicit_fixture_path_cannot_be_paired_with_another_installed_bundle(self):
        fixture=self.cold_multilingual_app()
        conflict=self.resolve(app=str(fixture['path']),bundle_id='com.apple.finder')
        self.assertFalse(conflict['ok'],conflict)
        self.assertIn('different apps',conflict['error'])

    def test_real_native_bundle_and_path_resolve_to_same_installed_app(self):
        bundled=self.resolve(app='com.apple.finder')
        self.assertTrue(bundled['ok'],bundled)
        path=self.resolve(app=bundled['data']['path'])
        self.assertEqual(path['data']['path'],bundled['data']['path'])

    def test_localized_netease_resolves_before_launch_or_model_guessing(self):
        if not Path('/Applications/NeteaseMusic.app').exists():self.skipTest('Real client not installed')
        named=self.resolve(app='网易云音乐');short=self.resolve(app='网易云');bundled=self.resolve(app='com.netease.163music')
        self.assertTrue(named['ok'],named)
        self.assertTrue(short['ok'],short)
        self.assertEqual(named['data']['path'],bundled['data']['path'])
        self.assertEqual(short['data']['path'],bundled['data']['path'])
        conflict=self.resolve(app='网易云音乐',bundle_id='com.apple.finder')
        self.assertFalse(conflict['ok']);self.assertIn('different apps',conflict['error'])

    def test_unknown_target_is_a_real_failure_not_another_app(self):
        value=self.resolve(app='claudex-nonexistent-application-837462')
        self.assertFalse(value['ok']);self.assertIn('No installed application',value['error'])

    def test_another_localized_client_and_english_query_share_the_same_resolver(self):
        if not Path('/Applications/哔哩哔哩.app').exists():self.skipTest('Real client not installed')
        named=self.resolve(app='哔哩哔哩');english=self.resolve(app='bilibili')
        bundled=self.resolve(app='com.bilibili.bilibiliPC')
        self.assertTrue(named['ok'],named);self.assertTrue(english['ok'],english)
        self.assertEqual(named['data']['path'],english['data']['path'])
        self.assertEqual(named['data']['path'],bundled['data']['path'])
