#!/usr/bin/env python3
"""Rebuild the pinned native engine with the reviewed background AX policy.

Run after preparing the exact upstream checkout and applying the bundled patch.
This publishes source provenance and signed payload hashes together; routine app
packaging consumes these fixed inputs without downloading or compiling Rust.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess

root=Path(__file__).resolve().parents[1]
parser=argparse.ArgumentParser()
parser.add_argument('--source',type=Path,default=root/'.build/AgentDesktopHostSource')
args=parser.parse_args()
source=args.source.resolve();vendor=root/'Resources/RuntimeBridge/AgentDesktop'
manifest=json.loads((vendor/'SOURCE.json').read_text())
commit=subprocess.check_output(['git','-C',str(source),'rev-parse','HEAD'],text=True).strip()
assert commit==manifest['commit'],'Wrong upstream revision'
patch=(vendor/'background-activation.patch').read_bytes()
diff=subprocess.check_output(['git','-C',str(source),'diff','--','crates/macos/src/tree/renderer_probe.rs'])
assert diff==patch,'Native source must match the reviewed background policy patch'
changed=subprocess.check_output(['git','-C',str(source),'diff','--name-only'],text=True).splitlines()
assert changed==['crates/macos/src/tree/renderer_probe.rs'],'Unexpected upstream modifications'
toolchain=subprocess.check_output(['rustup','show','active-toolchain'],cwd=root,text=True).split()[0]
# Make compiler diagnostics independent of the builder's home and checkout.
# Cargo's encoded form also handles spaces in macOS volume names.
cargo_home=Path(os.environ.get("CARGO_HOME",Path.home()/".cargo")).resolve()
remap=[f"--remap-path-prefix={cargo_home}=/cargo", f"--remap-path-prefix={source}=/agent-desktop"]
build_env={**os.environ,'RUSTUP_TOOLCHAIN':toolchain,'CARGO_ENCODED_RUSTFLAGS':"\x1f".join(remap)}
subprocess.run(['cargo','build','--locked','--release','-p','agent-desktop','--bin','agent-desktop'],cwd=source,env=build_env,check=True)
arch='arm64' if platform.machine()=='arm64' else 'x64'
binary=source/'target/release/agent-desktop'
subprocess.run(['codesign','--force','--sign','-',str(binary)],check=True)
assert bytes(str(Path.home()),'utf-8') not in binary.read_bytes(), 'Unexpected local build path'
manifest.setdefault('upstream_files',dict(manifest['files']))
out=vendor/arch/'agent-desktop';out.write_bytes(binary.read_bytes());out.chmod(0o755)
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
manifest['files'][str(out.relative_to(vendor))]=sha(out)
manifest['files']['background-activation.patch']=sha(vendor/'background-activation.patch')
manifest['native_build']=dict(arch=arch,source_commit=commit,patch_sha256=sha(vendor/'background-activation.patch'),
    source_files={'crates/macos/src/tree/renderer_probe.rs':sha(source/'crates/macos/src/tree/renderer_probe.rs')},
    rustc=subprocess.check_output(['rustc','--version'],env=build_env,text=True).strip())
(vendor/'SOURCE.json').write_text(json.dumps(manifest,indent=2)+'\n')
print('Published source-verified agent-desktop background build for '+arch)
