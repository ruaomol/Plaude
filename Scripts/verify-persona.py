"""Verify the complete user-authored persona is published without extra layers."""
from pathlib import Path
import json

root = Path(__file__).resolve().parents[1]
soul = (root / 'Resources/Identity.md').read_text()
assert soul == (root / 'Resources/Persona/Claudex.md').read_text(), 'Publish the complete persona verbatim'
assert soul.startswith('# Plaude\n')
assert len(soul.encode()) <= 16000, 'SOUL is character and voice, not an extra agent harness'
for retired in ('<claude_behavior>', '<persistent_memory>', '<capabilities_and_skills>', 'tool_call', 'MEMORY.md', 'USER.md'):
    assert retired not in soul, retired
print(json.dumps({'nativePersonaLayers': ['SOUL.md', 'memories/USER.md', 'memories/MEMORY.md'],
                  'soulCharacters': len(soul), 'soulBytes': len(soul.encode()), 'completeUserPersona': True, 'appendedVoiceSections': False, 'extraCoworkHarness': False}))
