"""Real competing processes, independent of the renderer's cached output."""
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import unittest

HELPER = Path(__file__).resolve().parents[2] / 'Scripts/with-renderer-build-lock.py'


class RendererBuildLockTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.lock = Path(folder.name) / 'build.lock'

    def start(self, code, shared=False):
        process = subprocess.Popen([sys.executable, str(HELPER), '--lock', str(self.lock), *(['--shared'] if shared else []), '--', sys.executable, '-u', '-c', code],
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        def cleanup():
            if process.poll() is None:
                process.terminate()
            try:
                process.communicate(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill(); process.communicate(timeout=5)
        self.addCleanup(cleanup)
        return process

    def entered(self, process):
        self.assertTrue(select.select([process.stdout], [], [], 5)[0], 'The fixture did not enter the lock')
        self.assertEqual(process.stdout.readline().strip(), 'entered')

    def test_competing_builds_do_not_enter_the_shared_cache_together(self):
        first = self.start("print('entered'); input(); print('finished')")
        self.entered(first)
        second = self.start("print('entered')")
        self.assertFalse(select.select([second.stdout], [], [], 0.2)[0], 'The second writer bypassed the lock')
        out, _ = first.communicate('\n', timeout=5)
        self.assertEqual(out.strip(), 'finished')
        self.assertEqual(first.returncode, 0)
        out, _ = second.communicate(timeout=5)
        self.assertEqual((second.returncode, out.strip()), (0, 'entered'))

    def test_terminated_owner_releases_the_os_lock_without_deleting_the_inode(self):
        first = self.start("print('entered'); input()")
        self.entered(first)
        inode = self.lock.stat().st_ino
        second = self.start("print('entered')")
        self.assertFalse(select.select([second.stdout], [], [], 0.2)[0])
        first.terminate(); first.communicate(timeout=5)
        out, _ = second.communicate(timeout=5)
        self.assertEqual((second.returncode, out.strip()), (0, 'entered'))
        self.assertEqual(self.lock.stat().st_ino, inode)

    def test_failure_status_and_direct_parent_identity_are_preserved(self):
        first = self.start("import os,sys; assert os.environ['CLAUDEX_RENDERER_BUILD_PARENT']==str(os.getppid()); sys.exit(7)")
        first.communicate(timeout=5)
        self.assertEqual(first.returncode, 7)
        second = self.start("print('entered')")
        out, _ = second.communicate(timeout=5)
        self.assertEqual((second.returncode, out.strip()), (0, 'entered'))

    def test_native_readers_share_a_complete_renderer_and_block_a_new_writer(self):
        first = self.start("print('entered'); input()", shared=True)
        self.entered(first)
        second = self.start("print('entered'); input()", shared=True)
        self.entered(second)
        writer = self.start("print('entered')")
        self.assertFalse(select.select([writer.stdout], [], [], 0.2)[0])
        first.communicate('\n', timeout=5)
        self.assertFalse(select.select([writer.stdout], [], [], 0.2)[0])
        second.communicate('\n', timeout=5)
        out, _ = writer.communicate(timeout=5)
        self.assertEqual((writer.returncode, out.strip()), (0, 'entered'))


if __name__ == '__main__':
    unittest.main()
