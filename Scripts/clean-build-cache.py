#!/usr/bin/env python3
"""Inspect, then optionally remove reproducible build/probe products only."""
from pathlib import Path
import argparse, datetime, json, os, shutil, subprocess, tempfile, fcntl

ROOT = Path(__file__).resolve().parents[1]
GENERATED = [
    'ClaudeSource', 'CodexPreviewReference', 'DesktopReferenceReview',
    'DesktopSurfaceReview', 'ArtifactEmptyReview', 'CompanionValidation',
    'PlaudeDropCheck.app', 'AgentDesktopFixture.app', 'CallFlowUpstream',
    'call-flow-test-deps', 'ChatSurfaceTests', 'AgentDesktopHostSource',
    'AgentDesktopUpstream', 'AgentDesktopReleaseSource', 'AgentDesktopNpm',
    'OrbCordisChecks', 'customization-extract', 'integration-extract',
    'agent-desktop-1.3.1-source.tar.gz', 'agent-desktop-1.3.1.tgz',
    'agent-desktop-fixture', 'code-workspace-checks', 'creative-playback-slim',
    'customization-checks', 'dictation-recognition-checks', 'dictation-state-checks',
    'selection-composer-checks', 'selection-surface-checks', 'selection-surface-current',
    'clawd-botdesktop', 'clawd-direct-visual', 'clawd-settings-visual-review',
]
COMPILER = ['Intermediates.noindex', 'SDKExplicitPrecompiledModules',
            'SDKStatCaches.noindex', 'ModuleCache.noindex', 'CompilationCache.noindex', 'v5', 'PCH']

def allocated(path):
    result = subprocess.run(['du', '-sk', str(path)], capture_output=True, text=True, check=True)
    return int(result.stdout.split()[0]) * 1024

def plan(root, compiler=False):
    build = root / '.build'
    if build.is_symlink() or build.resolve().parent != root.resolve():
        raise ValueError('Build directory must belong to this checkout')
    result = [build / name for name in GENERATED]
    fixture_names = {p.stem.lower() for p in (root / 'Tests/ClawdNativeChecks').glob('*.swift')}
    for p in build.glob('clawd-*'):
        name = p.name.removeprefix('clawd-')
        if p.is_file() and (name in fixture_names or name == 'native-checks' or
                           any(name.startswith(n + '-') for n in fixture_names)):
            result.append(p)
    if compiler:
        result += [build / 'out' / name for name in COMPILER]
    return [p for p in result if p.exists() and not p.is_symlink() and p.resolve().is_relative_to(build.resolve())]

def research_caches():
    # Exact generated/downloaded locations only; retain research source and evidence.
    tmp = Path(tempfile.gettempdir()).resolve()
    candidates = [Path('/private/tmp') / name / 'node_modules' for name in
                  ['plaude-coopanion-test-runner', 'plaude-mg-render-smoke', 'plaude-remocn-render']]
    candidates += [Path('/private/tmp/plaude-creative-archives'), tmp / 'plaude-shotcraft-preview-cache']
    return [p for p in candidates if p.exists() and not p.is_symlink() and
            p.resolve() == p and p.stat().st_uid == os.getuid()]

def require_idle(paths):
    processes = subprocess.check_output(['ps', '-axo', 'pid=,comm=,args='], text=True, errors='replace')
    for line in processes.splitlines():
        columns = line.split(None, 2)
        if len(columns) < 3 or int(columns[0]) == os.getpid():
            continue
        pid, command, args = columns
        if 'clean-build-cache.py' in args:
            continue
        if any(str(p) in args for p in paths):
            raise RuntimeError(f'Cache is in use by process {pid}: {command}')
        if Path(command).name in {'swift-build', 'swiftc', 'swift-frontend'}:
            cwd = subprocess.run(['lsof', '-a', '-p', pid, '-d', 'cwd', '-Fn'], capture_output=True, text=True, errors='replace')
            if any(line.startswith('n' + str(ROOT)) for line in cwd.stdout.splitlines()):
                raise RuntimeError(f'Project compiler is still running: {pid}')

    # Also catch a server whose arguments are relative to a cache working directory,
    # or a process reading an asset without naming it on its command line.
    opened = subprocess.run(['lsof', '-u', str(os.getuid()), '-Fn'], capture_output=True, text=True)
    if opened.returncode not in (0, 1):
        raise RuntimeError('Cannot verify open cache files')
    for line in opened.stdout.splitlines():
        if line.startswith('n/'):
            file = Path(line[1:])
            if any(file == p or file.is_relative_to(p) for p in paths):
                raise RuntimeError(f'Cache has an open file: {file}')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true', help='Remove the listed generated products; default only reports.')
    parser.add_argument('--compiler-cache', action='store_true', help='Also remove intermediate compiler/module caches; keep final products.')
    parser.add_argument('--research-cache', action='store_true', help='Also remove known temporary downloads, preview caches and research npm installs.')
    parser.add_argument('--reference-cache', action='store_true', help='Remove reproducible extracted references, keeping pinned source snapshots and renderer products.')
    parser.add_argument('--verification-root', type=Path, help='Retire an owned temporary UI checkout, retaining its evidence first.')
    parser.add_argument('--report', type=Path, default=ROOT / 'Artifacts/build-cache-cleanup/last.json')
    args = parser.parse_args()
    paths = plan(ROOT, args.compiler_cache)
    if args.reference_cache:
        cache = ROOT / '.build/ReferenceCache'
        if cache.is_dir() and not cache.is_symlink() and cache.resolve() == cache:
            paths.append(cache)
    if args.research_cache:
        paths += research_caches()
    temporary = None
    if args.verification_root and args.verification_root.exists():
        temporary = args.verification_root.resolve()
        assert temporary.name.startswith('plaude-ui-check-') and temporary.parent.name == 'T'
        resources = temporary / 'Resources'
        assert resources.is_symlink() and resources.resolve() == ROOT / 'Resources', 'Not this repository\'s temporary verification tree'
        assert (temporary / 'Package.swift').is_file()
        paths.append(temporary)
    rows = [{'path': str(p), 'allocatedBytes': allocated(p)} for p in paths]
    if any(args.report.resolve().is_relative_to(p.resolve()) for p in paths):
        raise ValueError('Cleanup evidence must be outside the products being removed')
    before = shutil.disk_usage(ROOT).free
    retained = None
    if args.apply:
        # Share the renderer's existing inode; never unlink this lock.
        lock_path = ROOT / '.build/renderer-build.lock'
        lock_path.parent.mkdir(parents=True, exist_ok=True)
        renderer_lock = lock_path.open('a')
        try:
            fcntl.flock(renderer_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError('Renderer build or native verification is active')
        require_idle(paths)
        if temporary and (temporary / 'Artifacts').is_dir():
            retained = args.report.parent / 'retained-verification-evidence'
            shutil.copytree(temporary / 'Artifacts', retained, dirs_exist_ok=True, symlinks=True)
        for p in paths:
            if p.is_dir():
                shutil.rmtree(p)
            else:
                p.unlink()
    report = {'applied': args.apply, 'products': rows, 'allocatedBytes': sum(r['allocatedBytes'] for r in rows),
              'freeBytesBefore': before, 'freeBytesAfter': shutil.disk_usage(ROOT).free,
              'retainedEvidence': str(retained) if retained else None,
              'protected': ['dist/Plaude.app', 'Resources', 'Sources', 'Artifacts', 'runtime and signing identity', 'workspaces and conversations', 'renderer lock and current renderer products'],
              'at': datetime.datetime.now(datetime.timezone.utc).isoformat()}
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(report, indent=2))

if __name__ == '__main__':
    main()
