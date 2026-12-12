import {spawnSync} from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'..');
// Start with no extracted reference cache: only maintained snapshots may supply it.
fs.mkdirSync(path.join(root,'.build'),{recursive:true});
const cache=fs.mkdtempSync(path.join(root,'.build/isolation-reference-'));
let run;
try { run=spawnSync(process.execPath,['--import',path.join(root,'Scripts/guard-claude-isolation.mjs'),path.join(root,'Web/ChatSurface/build.mjs')],{cwd:root,encoding:'utf8',env:{...process.env,PLAUDE_REFERENCE_CACHE:cache}});
} finally { fs.rmSync(cache,{recursive:true,force:true}); }
if(run.status!==0){process.stderr.write(run.stderr||run.stdout);process.exit(run.status||1);}
const check=spawnSync('python3',[path.join(root,'Scripts/with-renderer-build-lock.py'),'--shared','--',process.execPath,path.join(root,'Scripts/check-bundled-renderer.mjs'),path.join(root,'.build')],{cwd:root,encoding:'utf8'});
if(check.status!==0){process.stderr.write(check.stderr);process.exit(check.status||1);}
const result={passed:true,productionBuildWithExternalClaudeAccessBlocked:true,coldReferenceCache:true,externalApplicationsBlocked:true,...JSON.parse(check.stdout)};
fs.mkdirSync(path.join(root,'Artifacts'),{recursive:true});
fs.writeFileSync(path.join(root,'Artifacts/renderer-isolation.json'),JSON.stringify(result,null,2)+'\n');
console.log(JSON.stringify(result));
