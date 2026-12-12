#!/usr/bin/env python3
"""Build a pinned, progressively loaded entrypoint without registering duplicate workflows."""
from pathlib import Path
import hashlib, json, shutil
ROOT=Path(__file__).resolve().parents[1]
source=ROOT/'Artifacts/mattpocock-skills/source'
out=ROOT/'Artifacts/mattpocock-skills/ask-matt'
revision='5beb35b040e3de97e54fa9e386d7e42d15c295c2'
out.mkdir(parents=True,exist_ok=True)
files={}; workflows=[]
for group in ['engineering','productivity']:
 for skill in sorted((source/'skills'/group).iterdir()):
  if not (skill/'SKILL.md').is_file(): continue
  workflows.append((skill.name,group))
  for original in sorted(skill.rglob('*')):
   if not original.is_file() or 'agents' in original.relative_to(skill).parts: continue
   relative=original.relative_to(skill)
   if relative.name=='SKILL.md': relative=relative.with_name('SKILL.source.md')
   target=out/'references'/group/skill.name/relative
   target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(original.read_bytes())
   files[str(target.relative_to(out))]=hashlib.sha256(original.read_bytes()).hexdigest()
for name in ['LICENSE','SCOPE.md']:
 shutil.copyfile(source/name,out/name)
index='\n'.join(f'- `{name}`: `references/{group}/{name}/SKILL.source.md`' for name,group in workflows)
(out/'references/INDEX.md').write_text('# Promoted workflows\n\n'+index+'\n')
(out/'SKILL.md').write_text('''---
name: ask-matt
description: Matt Pocock workflows on explicit request (ask-matt / Matt Pocock). Load only the requested workflow; ordinary conversations use the host runtime and installed native skills.
---

# Ask Matt — runtime adapter

Use this entrypoint when the user explicitly requests Matt Pocock's skills or a named Matt workflow. This preserves the upstream router's manual invocation policy. It is an optional workflow library, not a persona, system prompt, or replacement for Pi/Codex's native skills.

1. Read `references/INDEX.md` to locate the requested workflow. For a routing question, read `references/engineering/ask-matt/SKILL.source.md`.
2. Read only the selected workflow and the supporting references it actually needs. The source texts are retained verbatim at the pinned revision. A `/flow-name` or cross-skill instruction refers to the corresponding bundled `SKILL.source.md`; it does not assume a separately installed slash command. Resolve sibling resources relative to that source file.
3. Apply the workflow within the user's current task and host instructions. Use tools, skills, memory, permissions and task state actually exposed by the current runtime. Reuse supplied requirements and existing project conventions; run setup only if the user requests setup. Do not change agent configuration as an incidental setup step.
4. If an equivalent native skill already handles the active task, use one coherent approach. Do not stack a second TDD/debug/review process or change the assistant's voice. Do not launch parallel agents unless the host policy and user authorization permit it. Replace unsupported orchestration with sequential work.
5. Pi memory belongs to its available native memory tool. Codex memory belongs to its supported runtime. Repository docs and workflow handoffs do not become persistent personal memory automatically. External actions follow the host's authorization rules.

The promoted engineering and productivity workflows are references, so discovery registers one entrypoint rather than overlapping copies of native skills. Experimental, miscellaneous and deprecated directories and repository-wide installers/hooks are excluded. No workflow resources are read during an unrelated conversation.
''')
(out/'agents').mkdir(exist_ok=True)
shutil.copyfile(source/'skills/engineering/ask-matt/agents/openai.yaml',out/'agents/openai.yaml')
(out/'provenance.json').write_text(json.dumps({'repository':'https://github.com/mattpocock/skills','revision':revision,'adapter':'Plaude runtime-neutral manual router','workflows':len(workflows),'source_sha256':files},indent=2)+'\n')
print(json.dumps({'bundle':str(out),'workflows':len(workflows),'source_files':len(files)}))
