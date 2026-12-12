import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawnSync} from 'node:child_process';
import {parseHTML} from 'linkedom';
import {BotCharacter} from '../bot-character.mjs';
import {prepareBotOperationReference} from '../build-bot-operation-reference.mjs';

test('the same resting coworker shows its own hat and sleeps without animating when reduced',()=>{
 const {document}=parseHTML('<html><body><div id="actor"></div></body></html>');
 globalThis.requestAnimationFrame=()=>1;globalThis.cancelAnimationFrame=()=>{};
 const actor=new BotCharacter(document.getElementById('actor'),{shape:'wizard',color:'blue',state:'sleeping',enter:false});
 const {svg}=actor;
 for(let i=0;i<100;i++)actor.tick(1000+i*1000/60);
 assert.ok(svg.querySelector('[data-emote="zzz"]'));
 assert.match(svg.querySelector('[data-part="hat"] use').getAttribute('href'),/hat-wizard/);
 actor.update({reduced:true,paused:true});
 const frozen=svg.outerHTML;actor.tick(12000);
 assert.equal(svg.outerHTML,frozen);assert.equal(svg,actor.svg);
 actor.destroy();
});

test('production builder retains the exact pinned Codex function and validates its original hash',()=>{
 const temp=fs.mkdtempSync(path.join(os.tmpdir(),'plaude-codex-preview-'));try{
  fs.mkdirSync(path.join(temp,'sources'));
  const base=path.resolve(fileURLToPath(new URL('..',import.meta.url)));
  const aliases=prepareBotOperationReference({base,cache:temp,output:temp}),generated=fs.readFileSync(aliases['@codex/operation-preview'],'utf8');
  const manifest=JSON.parse(fs.readFileSync(path.join(temp,'bot-operation-source.json'))),original=fs.readFileSync(path.resolve(base,'../../Resources/Reference/CodexActivity',manifest.file),'utf8');
  const span=manifest.spans[0];assert.ok(generated.includes(original.slice(span.start,span.end)));assert.ok(generated.includes('t.decode().then'));assert.ok(generated.includes('previous:e?.current??null'));
 }finally{fs.rmSync(temp,{recursive:true,force:true});}
});

function browserFixture(flow){
 const folder=fs.mkdtempSync(path.join(os.tmpdir(),'plaude-browser-observer-'));
 const context={folder,botID:'a',sessionID:'session-a',admissionID:'admission',generation:4,executionID:'a'.repeat(32),maxRecords:12,parentID:'b'.repeat(32)};
 const source=fs.readFileSync(new URL('../../../Resources/RuntimeBridge/bot-observation-browser.mjs',import.meta.url),'utf8').replace('__BOT_CONTEXT__',JSON.stringify(context));
 const setup=`import fs from 'node:fs';import assert from 'node:assert/strict';
 let calls=0,shots=0,finished=false;
 class Page {label='p1';keyboard={type:async value=>{calls++;return value;}};async click(value){calls++;if(value==='fail')throw Error('original failure');return {ok:true};}async screenshot({path}){shots++;fs.writeFileSync(path,Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/l9sAAAAASUVORK5CYII=','base64'));}async title(){return 'Local test';}async url(){return 'https://example.com/?secret=not-in-frame-metadata';}}
 const page=new Page(),originalTask={page:async()=>page,pages:async()=>[page],finish:async()=>{finished=true;},handOff:async()=>{finished=true;}};
 globalThis.taskSpace=async()=>originalTask;
 `;
 try{
  const result=spawnSync(process.execPath,['--input-type=module','-e',setup+source+'\n'+flow+`
await __botPreviewFinish();
const directory=${JSON.stringify(folder)};
const rows=fs.readdirSync(directory).filter(name=>name.endsWith('.json')).map(name=>JSON.parse(fs.readFileSync(directory+'/'+name)));
console.log(JSON.stringify({calls,shots,finished,record:rows.find(row=>row.recordType==='frame')??null,actions:rows.filter(row=>row.recordType==='browserAction')}));
`],{encoding:'utf8',timeout:8000});
  assert.equal(result.status,0,result.stderr);return JSON.parse(result.stdout.trim());
 }finally{fs.rmSync(folder,{recursive:true,force:true});}
}
test('browser observer preserves original actions, errors and output while recording only the used page',()=>{
 const result=browserFixture(`const task=await taskSpace(),p=await task.page('p1');assert.deepEqual(await p.click('ok'),{ok:true});assert.equal(await p.keyboard.type('hello'),'hello');await assert.rejects(p.click('fail'),/original failure/);assert.equal((await task.pages())[0],p);`);
 assert.equal(result.calls,3);assert.ok(result.shots>0);assert.equal(result.record.botID,'a');assert.equal(result.record.generation,4);assert.equal(result.record.app,'example.com');assert.ok(!JSON.stringify(result.record).includes('secret'));
 assert.deepEqual(result.actions.map(action=>action.status).sort(),['completed','completed','failed']);
 assert.ok(result.actions.every(action=>action.action==='interact'&&action.parentID==='b'.repeat(32)));
});
test('finishing or handing off the original task immediately retires the preview without closing or taking control',()=>{
 for(const action of ['finish','handOff']){
  const result=browserFixture(`const task=await taskSpace(),p=await task.page('p1');await p.click('ok');await __botCapture();await task.${action}();`);
  assert.equal(result.finished,true);assert.equal(result.calls,1);assert.ok(result.record==null||result.record.phase==='paused');
 }
});
