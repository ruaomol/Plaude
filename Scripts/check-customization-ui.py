#!/usr/bin/env python3
"""Exercise the production observable catalog/cache without touching user settings."""
from pathlib import Path
import subprocess
import platform
from plaude_probe_link import plaude_probe_dependencies

root=Path(__file__).resolve().parents[1]
def run(args):subprocess.run([str(x) for x in args],cwd=root,check=True)
run(['swift','build','-c','debug'])
products=Path(subprocess.check_output(['swift','build','-c','debug','--show-bin-path'],cwd=root,text=True).strip())
modules=list((root/'.build').glob('**/Debug/Plaude-p.build/Objects-normal/*/Plaude.swiftmodule'))
assert len(modules)==1
objects=[p for p in modules[0].parent.glob('*.o') if p.name!='PlaudeApp.o']
output=root/'.build/customization-checks'
run(['swiftc','-parse-as-library','-target',platform.machine()+'-apple-macos14.0','-I',modules[0].parent,'-I',products,root/'Tests/CustomizationChecks/main.swift',*objects,*plaude_probe_dependencies(products),'-o',output])
run([output])
