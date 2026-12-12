#!/usr/bin/env python3
"""Verify the unmodified Point Taken ink source and its pinned references/notices."""
import hashlib
import json
import argparse
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--resources', type=Path, help='also verify a staged application Resources directory')
    args = parser.parse_args()
    root = (Path(__file__).resolve().parents[1] / 'Resources/Companion/PointTaken').resolve()
    manifest = json.loads((root / 'UPSTREAM.json').read_text())
    assert manifest['repository'] == 'https://github.com/yanshuxiang/point-taken'
    assert manifest['commit'] == 'fc7229517ba80fe3a6a39e6bb16ee4d821851421'
    assert manifest['license'] == 'GPL-3.0'
    expected = {
        'LICENSE': 'LICENSE',
        'NOTICE': 'NOTICE',
        'README.zh-CN.md': 'README.zh-CN.md',
        'Source/Ink.swift': 'app/macos/Sources/PointTakenCore/Ink.swift',
        'Reference/InkPaths.swift': 'app/macos/Sources/PointTakenApp/Capture/InkPaths.swift',
        'Reference/BoardMotion.swift': 'app/macos/Sources/PointTakenApp/Capture/BoardMotion.swift',
        'Reference/BoardEvidence.swift': 'app/macos/Sources/PointTakenCore/BoardEvidence.swift',
    }
    seen = set()
    for entry in manifest['files']:
        name = entry['file']
        assert name not in seen and name in expected, f'unexpected or duplicate file: {name}'
        seen.add(name)
        assert entry['upstream'] == expected[name], f'upstream path changed: {name}'
        path = (root / name).resolve()
        assert path.is_relative_to(root), f'path outside pinned source: {name}'
        assert hashlib.sha256(path.read_bytes()).hexdigest() == entry['sha256'], f'source changed: {name}'
    assert seen == set(expected), 'missing pinned source or license'
    actual = {str(path.relative_to(root)) for path in root.rglob('*') if path.is_file()}
    assert actual == seen | {'UPSTREAM.json'}, f'unlisted files: {actual - seen}'
    if args.resources:
        staged = (args.resources / 'Companion/PointTaken').resolve()
        for name in seen | {'UPSTREAM.json'}:
            assert (staged / name).read_bytes() == (root / name).read_bytes(), f'staged source changed: {name}'
        notice = Path('ThirdPartyNotices/PointTaken.txt')
        assert (args.resources / notice).read_bytes() == (root.parents[1] / notice).read_bytes(), 'staged Point Taken notice changed'
    print(f'PASS: {len(seen)} pinned Point Taken inputs; original Ink.swift, reference motion/evidence, GPL and notices')


if __name__ == '__main__':
    main()
