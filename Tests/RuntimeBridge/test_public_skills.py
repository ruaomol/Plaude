"""Offline public-export checks with no access to installed agents or user state."""
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock

BASE = Path(__file__).resolve().parents[2] / 'Resources/RuntimeBridge'


class PublicSkills(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.bridge = self.home / 'Resources/RuntimeBridge'
        self.bridge.mkdir(parents=True)
        for name in ('creative_skills.py', 'pi_bridge.py', 'pi_catalog.py', 'pi_skills.py'):
            shutil.copyfile(BASE / name, self.bridge / name)
        spec = importlib.util.spec_from_file_location('creative_export_probe', self.bridge / 'creative_skills.py')
        self.adapter = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.adapter)

    def command(self, operation, **fields):
        process = subprocess.run(
            [sys.executable, '-B', str(self.bridge / 'pi_bridge.py')], cwd=self.home,
            env={'HOME': str(self.home), 'PATH': os.defpath, 'PYTHONNOUSERSITE': '1',
                 'XDG_STATE_HOME': str(self.home / 'state'), 'PI_CODING_AGENT_DIR': str(self.home / 'agent')},
            input=json.dumps(dict(operation=operation, **fields)), capture_output=True, text=True, check=True)
        response = json.loads(process.stdout)
        self.assertTrue(response['ok'])
        return response['result']

    def test_export_and_package_only_suppress_missing_builtins(self):
        for root in (self.bridge.parent, self.bridge):
            with self.subTest(root=root):
                marker = root / 'PublicEdition.json'
                marker.write_text('{}')
                ctx = Mock()
                self.adapter.register(ctx)
                ctx.register_skill.assert_not_called()
                self.assertFalse(self.adapter.install(self.bridge, self.home / 'plugin', self.fail))
                self.assertFalse((self.home / 'plugin').exists())
                marker.unlink()

    def test_unmarked_full_and_incomplete_install_are_not_silently_skipped(self):
        ctx = Mock()
        self.adapter.register(ctx)
        self.assertEqual([call.args[0] for call in ctx.register_skill.call_args_list], list(self.adapter.NAMES))
        (self.bridge / 'PublicEdition.json').write_text('{}')
        vendor = self.bridge / 'Vendor/Creative'
        vendor.mkdir(parents=True)
        (vendor / 'SOURCE.json').write_text('{"version":1,"libraries":[]}')
        with self.assertRaisesRegex(ValueError, 'Invalid creative source manifest'):
            self.adapter.verified_manifest(self.bridge)
        ctx.reset_mock()
        self.adapter.register(ctx)
        self.assertEqual(ctx.register_skill.call_count, len(self.adapter.NAMES))

    def test_control_plane_and_user_installed_names_work_without_creative_assets(self):
        (self.bridge / 'PublicEdition.json').write_text('{}')
        agent = self.home / 'agent'
        user = agent / 'local-package/skills'
        for name in (*self.adapter.NAMES, 'other'):
            skill = user / name
            skill.mkdir(parents=True)
            (skill / 'SKILL.md').write_text('user: ' + name)
        (agent / 'settings.json').write_text(json.dumps({'packages': ['local-package']}))
        self.assertTrue(self.command('install')['health']['ready'])
        self.assertEqual(self.command('begin', sessionID='test')['backend'], 'pi')
        self.assertEqual(self.command('read', sessionID='test')['sessionID'], 'test')
        self.assertEqual(self.command('customizations', action='skill_sources')['sources'],
                         [{'name': 'local-package', 'path': str(user.resolve())}])
        self.assertEqual(self.command('skills_market', action='installed')['installed'], [])
        for name in (*self.adapter.NAMES, 'other'):
            self.assertEqual((user / name / 'SKILL.md').read_text(), 'user: ' + name)


if __name__ == '__main__':
    unittest.main()
