#!/usr/bin/env python3
"""Serialize source extraction and bundling with an OS-owned workspace lock."""
import argparse
import fcntl
import os
from pathlib import Path
import signal
import subprocess
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--lock', type=Path, default=Path(__file__).resolve().parents[1] / '.build/renderer-build.lock')
parser.add_argument('--shared', action='store_true', help='Keep a completed renderer stable while a native fixture reads it')
parser.add_argument('command', nargs=argparse.REMAINDER)
args = parser.parse_args()
command = args.command[1:] if args.command[:1] == ['--'] else args.command
if not command:
    parser.error('A build command is required')
args.lock.parent.mkdir(parents=True, exist_ok=True)
child = None


def stop(signum, _frame):
    signal.signal(signum, signal.SIG_DFL)
    if child is not None and child.poll() is None:
        child.send_signal(signum)
    # Do not re-enter Popen.wait from a signal handler: its waitpid lock may
    # already be held. Unwind first, then reap below while retaining our flock.
    raise SystemExit(128 + signum)


signal.signal(signal.SIGINT, stop)
signal.signal(signal.SIGTERM, stop)
with args.lock.open('a') as lock:
    mode = fcntl.LOCK_SH if args.shared else fcntl.LOCK_EX
    try:
        fcntl.flock(lock, mode | fcntl.LOCK_NB)
    except BlockingIOError:
        print('Waiting for the existing renderer build to finish.', file=sys.stderr, flush=True)
        fcntl.flock(lock, mode)
    # The child verifies its direct parent. The lock is never removed: a new
    # inode would let another build bypass a live holder. The OS releases it on exit.
    child = subprocess.Popen(command, env={**os.environ, 'PLAUDE_RENDERER_BUILD_PARENT': str(os.getpid())})
    try:
        result = child.wait()
    except BaseException:
        child.wait()
        raise
    raise SystemExit(result if result >= 0 else 128 - result)
