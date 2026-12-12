import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {closure} from '../../../Scripts/inspect-renderer-closure.mjs';
test('original source extraction retains write-only module state used by effects',()=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'plaude-closure-'));
 try {fs.writeFileSync(path.join(root,'fixture.js'),'let timer;let visits=0;function register(){timer??=setTimeout(()=>{timer=null;visits++},0)}');const result=closure('fixture.js',['register'],[],root);assert.deepEqual(new Set(result.declarations.map(x=>x.name)),new Set(['timer','visits','register']));}
 finally{fs.rmSync(root,{recursive:true,force:true});}
});
