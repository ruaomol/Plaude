import test from'node:test';import assert from'node:assert/strict';
import{createModRuntime}from'../mods-runtime.mjs';
import{modStoreRequest}from'../mods-store-request.mjs';
test('a worker cannot replace its native module identity, revision or receipt',()=>{
 const owner={id:'own-mod',revision:'verified-source'};
 for(const field of ['modID','revision','requestID'])assert.throws(()=>modStoreRequest(owner,'native-receipt',{key:'count',value:1,[field]:'foreign'}),/Unsupported/);
 assert.deepEqual(modStoreRequest(owner,'native-receipt',{key:'count',value:1}),{key:'count',value:1,remove:false,modID:'own-mod',revision:'verified-source',requestID:'native-receipt'});
});
test('UI Mod middleware preserves native input and rejects tool interception',async()=>{
 const runtime=createModRuntime({request:async()=>{},changed:()=>{}});let seen;
 await runtime.load(on=>{assert.throws(()=>on('tool.call',()=>{}),/Unsupported/);on('session.start',($,e,next)=>{assert.ok(Object.isFrozen(e));seen=e.sessionId;return next(e);});},{name:'test'},{sessionID:'native'});
 assert.equal(seen,'native');
});
test('UI callback expires after a redraw; failed native persistence does not report success',async()=>{
 let count=0;const runtime=createModRuntime({request:async()=>{throw Error('native store unavailable');},changed:()=>{}});
 await runtime.load(on=>on('ui.render',{component:'AbovePrompt'},($,e)=>$.ui.resolve(e).Button({key:'counter',label:String(count),onPress:async()=>{await $.store.set('count',count+1);count++;}})),{name:'test'},{});
 const first=await runtime.draw();await assert.rejects(runtime.interact({held:first.band.held,element:'counter',event:{type:'press'}}),/unavailable/);assert.equal(count,0);
 await runtime.draw();await assert.rejects(runtime.interact({held:first.band.held,element:'counter',event:{type:'press'}}),/expired/);
});
