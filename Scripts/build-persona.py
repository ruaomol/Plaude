"""Publish the user's complete Plaude persona to the native Pi SOUL layer.

Only the character and conversation voice live here. Pi owns tool policy,
USER.md and MEMORY.md. The editable source already includes its conversation
voice; publishing it must never append another voice or rewrite the user's text.
"""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def render():
    return (ROOT / 'Resources/Persona/Claudex.md').read_text(encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    content = render()
    destination = ROOT / 'Resources/Identity.md'
    assert len(content.encode()) <= 16000, 'Only character and conversation voice belong in SOUL'
    if args.check:
        assert destination.read_text() == content, 'SOUL differs from the complete user-authored persona'
    else:
        destination.write_text(content)
    print(json.dumps({'nativePersonaLayers': ['SOUL.md', 'memories/USER.md', 'memories/MEMORY.md'],
                      'completePersonaSource': 'Resources/Persona/Claudex.md', 'appendedVoiceSections': False, 'soulCharacters': len(content),
                      'soulBytes': len(content.encode()), 'sha256': hashlib.sha256(content.encode()).hexdigest()}))
