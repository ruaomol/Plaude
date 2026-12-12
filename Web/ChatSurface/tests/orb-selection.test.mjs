import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';

function fixture(){
 const events=[],timers=new Map();let now=0,id=0,trusted=false;
 const ports={
  enabled:()=>true,start:()=>{events.push(['start']);return true;},stop:()=>events.push(['stop']),
  ownPid:()=>123,exclude:value=>events.push(['exclude',value]),lastFront:()=>17,
  trusted:()=>trusted,now:()=>now,language:()=> 'zh',setLanguage:value=>events.push(['language',value]),
  show:value=>events.push(['show',JSON.parse(JSON.stringify(value))]),hide:()=>events.push(['hide']),
  pointer:(x,y)=>events.push(['pointer',x,y]),toolbarVisible:value=>events.push(['visible',value]),
  attach:text=>events.push(['attach',text]),translate:(text,language)=>events.push(['translate',text,language]),
  openExternal:url=>events.push(['open',url]),activate:pid=>events.push(['activate',pid]),
  timer:(fn,ms,repeats)=>{const key=++id;timers.set(key,{fn,ms,repeats});return key;},clearTimer:key=>timers.delete(key),
 };
 const context=vm.createContext({console});
 vm.runInContext(fs.readFileSync(new URL('../../../.build/ChatSurface/companion-selection.js',import.meta.url),'utf8'),context);
 const policy=context.ClawdSelection.createSelectionPolicy(ports);policy.sync();
 return {policy,events,timers,time:value=>{now=value;},trust:value=>{trusted=value;}};
}
const selection={type:'selection',pid:17,bundle:'own.test',text:'真实选文',x:100,y:200,bounds:{x:100,y:180,width:120,height:20}};

test('native exclusion uses the actual comma-separated C reader contract',()=>{
 const f=fixture();
 assert.equal(f.events.find(x=>x[0]==='exclude')[1],'123,123');
 f.policy.stop();
});

test('retained Orb selection policy accepts native delayed selections and deduplicates by source for three seconds',()=>{
 const f=fixture();f.policy.onHelperEvent(selection);
 f.time(1800);f.policy.onHelperEvent(selection);
 assert.equal(f.events.filter(x=>x[0]==='show').length,1);
 f.time(3100);f.policy.onHelperEvent(selection);
 f.policy.onHelperEvent({...selection,pid:18});
 assert.equal(f.events.filter(x=>x[0]==='show').length,3);
 f.policy.stop();assert.equal(f.timers.size,0);
});
test('running work, native input and a lasso each suspend only the global selection toolbar',()=>{
 const f=fixture();
 for(const method of ['setSessionRunning','setHidInput','setLassoActive']){
  f.policy[method](true);f.policy.onHelperEvent(selection);
  assert.equal(f.events.filter(x=>x[0]==='show').length,0);
  f.policy[method](false);
 }
 f.policy.onHelperEvent(selection);assert.equal(f.events.filter(x=>x[0]==='show').length,1);
});
test('translation stays outside the conversation and restores the source focus through the original native ports',()=>{
 const f=fixture();f.policy.onHelperEvent(selection);f.policy.translate();
 assert.deepEqual(f.events.filter(x=>x[0]==='translate'),[['translate','真实选文','zh']]);
 assert.equal(f.events.filter(x=>x[0]==='attach').length,0);
 assert.deepEqual(f.events.filter(x=>x[0]==='activate'),[['activate',17]]);
 const timer=[...f.timers.values()].find(t=>t.ms===80);assert.ok(timer);timer.fn();
 assert.equal(f.events.filter(x=>x[0]==='activate').length,2);
});
test('send attaches the original quote and search opens an encoded external result without sending a prompt',()=>{
 const f=fixture();f.policy.onHelperEvent(selection);f.policy.sendToAgent();f.policy.search();
 assert.deepEqual(f.events.filter(x=>x[0]==='attach'),[['attach','真实选文']]);
 assert.equal(f.events.find(x=>x[0]==='open')[1],`https://www.bing.com/search?q=${encodeURIComponent('真实选文')}`);
});
test('an unavailable AX permission can rearm the reader when granted without requesting it in a loop',()=>{
 const f=fixture();f.policy.onHelperEvent({type:'untrusted'});
 const timer=[...f.timers.values()].find(t=>t.ms===1000);assert.ok(timer);
 f.trust(true);timer.fn();
 assert.equal(f.events.filter(x=>x[0]==='start').length,2);
 f.policy.stop();assert.equal(f.timers.size,0);
});

test('an explicit permission recheck stops and resynchronizes the original reader',()=>{
 const f=fixture();f.policy.onHelperEvent({type:'untrusted'});
 assert.equal(f.timers.size,1);
 f.policy.stop();f.trust(true);f.policy.sync();
 assert.equal(f.timers.size,0);
 assert.equal(f.events.filter(x=>x[0]==='start').length,2);
 assert.equal(f.events.filter(x=>x[0]==='stop').length,1);
 f.policy.onHelperEvent(selection);
 assert.equal(f.events.filter(x=>x[0]==='show').length,1);
 f.policy.stop();
});
