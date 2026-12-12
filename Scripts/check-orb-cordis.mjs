import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {verifyOrbSource} from '../Web/ChatSurface/orb-source.mjs';
verifyOrbSource();
const root=path.resolve(new URL('../',import.meta.url).pathname),vendor=path.join(root,'Resources/Companion/OrbCordis'),output=path.join(root,'.build/OrbCordisChecks');
for(const dir of ['tests','assets','src'])fs.mkdirSync(path.join(output,dir),{recursive:true});
fs.writeFileSync(path.join(output,'package.json'),'{"type":"module"}');
for(const file of ['lasso-geometry.ts','overlay-geometry.ts'])fs.copyFileSync(path.join(vendor,'Source',file),path.join(output,'src',file));
fs.copyFileSync(path.join(vendor,'Source/transcript-model.js'),path.join(output,'assets/transcript-model.js'));
for(const file of ['transcript-model.test.ts','lasso-geometry.test.ts','overlay-geometry.test.ts']){
  let source=fs.readFileSync(path.join(vendor,'Tests',file),'utf8');
  // Three checks describe the unimported dsh floating-ball shell. The retained
  // algorithms run their original tests; the Claude/native host has its own QA.
  source=source.replace("describe('ball page module'", "describe.skip('ball page module'");
  fs.writeFileSync(path.join(output,'tests',file),source);
}
const result=spawnSync(process.execPath,['--test',...['transcript-model','lasso-geometry','overlay-geometry'].map(name=>path.join(output,'tests',name+'.test.ts'))],{stdio:'inherit'});
process.exit(result.status??1);
