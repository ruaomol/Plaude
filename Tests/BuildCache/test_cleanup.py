"""Destructive cleanup boundaries, using disposable trees only."""
from pathlib import Path
from unittest import TestCase, mock
import importlib.util, tempfile

spec = importlib.util.spec_from_file_location('cleanup', Path(__file__).resolve().parents[2] / 'Scripts/clean-build-cache.py')
cleanup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cleanup)

class CleanupChecks(TestCase):
    def test_plan_preserves_sources_locks_products_and_evidence(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in ['Sources/a.swift', 'Resources/model.bin', 'Artifacts/evidence.png', 'dist/Plaude.app/a',
                         '.build/renderer-build.lock', '.build/ChatSurface/index.html', '.build/ChatReference/source.json',
                         '.build/out/Products/Debug/Claudex', '.build/CompanionValidation/index.html',
                         '.build/out/Intermediates.noindex/a.o', '.build/clawd-botloading-123', '.build/clawd-unknown',
                         'Tests/ClawdNativeChecks/BotLoading.swift']:
                p = root / name; p.parent.mkdir(parents=True, exist_ok=True); p.write_text('keep or reproduce')
            self.assertEqual({p.relative_to(root).as_posix() for p in cleanup.plan(root)},
                             {'.build/CompanionValidation', '.build/clawd-botloading-123'})
            for path in cleanup.plan(root, compiler=True):
                if path.is_dir(): cleanup.shutil.rmtree(path)
                else: path.unlink()
            for name in ['Sources/a.swift', 'Resources/model.bin', 'Artifacts/evidence.png', 'dist/Plaude.app/a',
                         '.build/renderer-build.lock', '.build/ChatSurface/index.html', '.build/ChatReference/source.json',
                         '.build/out/Products/Debug/Claudex', '.build/clawd-unknown']:
                self.assertTrue((root / name).is_file(), name)

    def test_never_follows_cache_symlinks(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / 'repo'; root.mkdir(); (root / '.build').mkdir()
            outside = Path(folder) / 'outside'; outside.mkdir(); (outside / 'Intermediates.noindex').mkdir()
            (root / '.build/CompanionValidation').symlink_to(outside, target_is_directory=True)
            (root / '.build/out').symlink_to(outside, target_is_directory=True)
            self.assertEqual(cleanup.plan(root, compiler=True), [])
            (root / '.build/out').unlink(); (root / '.build/CompanionValidation').unlink(); (root / '.build').rmdir()
            (root / '.build').symlink_to(outside, target_is_directory=True)
            with self.assertRaises(ValueError): cleanup.plan(root, compiler=True)

    def test_active_fixture_prevents_deletion(self):
        target = Path('/a/repo/.build/clawd-botloading-123')
        with mock.patch.object(cleanup.subprocess, 'check_output', return_value=f'999 swift {target}\n'):
            with self.assertRaisesRegex(RuntimeError, 'in use'): cleanup.require_idle([target])

    def test_open_file_prevents_deletion(self):
        target = Path('/a/repo/.build/ReferenceCache')
        with mock.patch.object(cleanup.subprocess, 'check_output', return_value=''), \
             mock.patch.object(cleanup.subprocess, 'run', return_value=mock.Mock(returncode=0, stdout=f'p999\nn{target}/source.js\n')):
            with self.assertRaisesRegex(RuntimeError, 'open file'):
                cleanup.require_idle([target])

