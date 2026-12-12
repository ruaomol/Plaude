#!/usr/bin/env python3
"""Run local PCM fixtures through production dictation or call recognition; no mic/network."""
from pathlib import Path
import subprocess,platform,sys
from plaude_probe_link import plaude_probe_dependencies

root=Path(__file__).resolve().parents[1]
def run(args):subprocess.run([str(x) for x in args],cwd=root,check=True)
run(['swift','build','-c','debug'])
products=Path(subprocess.check_output(['swift','build','-c','debug','--show-bin-path'],cwd=root,text=True).strip())
modules=list((root/'.build').glob('**/Debug/Plaude-p.build/Objects-normal/*/Plaude.swiftmodule'))
assert len(modules)==1
objects=[p for p in modules[0].parent.glob('*.o') if p.name!='PlaudeApp.o']
source='State.swift' if sys.argv[1:]==['state'] else 'Recognition.swift'
output=root/('.build/dictation-state-checks' if source=='State.swift' else '.build/dictation-recognition-checks')
run(['swiftc','-parse-as-library','-target',platform.machine()+'-apple-macos14.0','-I',modules[0].parent,'-I',products,root/'Tests/DictationChecks'/source,*objects,*plaude_probe_dependencies(products),'-o',output])
run([output,*([] if source=='State.swift' else sys.argv[1:])])
