import test from 'node:test';
import assert from 'node:assert/strict';
import {BotThreadActionScope,BotThreadHistoryCache,botThreadScope} from '../bot-thread-ownership.mjs';

test('A→B→A retires captured controls and queued scroll callbacks, even with repeated canonical IDs',()=>{
 const owner=new BotThreadActionScope(),calls=[],post=(...args)=>calls.push(args);
 const a={profile:'owner',sessionID:'a',renderToken:'a-visit'},b={...a,sessionID:'b',renderToken:'b-visit'};
 const old=owner.update(botThreadScope(a)),late=owner.bind(old,post,'a',{profile:'owner',renderToken:'a-visit'});
 owner.update(botThreadScope(b));const current=owner.update(botThreadScope({...a,renderToken:'a-second'}));
 late('viewportPosition','',{top:910,pinned:false});late('file','old-file');assert.deepEqual(calls,[]);
 owner.bind(current,post,'a',{profile:'owner',renderToken:'a-second'})('file','real-file',{sessionID:'forged',profile:'foreign',renderToken:'old'});
 assert.deepEqual(calls,[['file','real-file',{sessionID:'a',profile:'owner',renderToken:'a-second'}]]);
});

test('same-scope streaming keeps controls alive; room revision, profile and document lifetime retire them',()=>{
 const owner=new BotThreadActionScope(),base={profile:'one',room:true,roomID:'r',roomRevision:'r1',renderToken:'visit'};
 const token=owner.update(botThreadScope(base));
 assert.equal(owner.update(botThreadScope({...base,items:[{text:'First stream chunk'}]})),token);
 for(const changed of [{...base,profile:'two'},{...base,roomRevision:'r2'},{...base,renderToken:'next'}]){
  const previous=owner.update(botThreadScope(base));owner.update(botThreadScope(changed));assert.equal(owner.valid(previous),false);
 }
 owner.retire();assert.equal(owner.valid(token),false);
});

test('Bot history reuses a native visit within one owner but never hydrates another profile or document from old partial rows',()=>{
 const cache=new BotThreadHistoryCache(),snapshot={profile:'one',intelligentSurfaceID:'document',sessionID:'same-id',items:[{id:'u',text:'Private original question'},{id:'r',text:'Private original answer'}]};
 const first=cache.update(snapshot).snapshots[0];cache.update({...snapshot,sessionID:'another'});
 assert.equal(cache.update(snapshot).snapshots.at(-1),first);
 const partial={...snapshot,partialItems:true,itemOrder:['u','r'],items:[{id:'r',text:'New owner answer'}]};
 const next=cache.update({...partial,profile:'two'}).snapshots[0];assert.deepEqual(next.items,[{id:'r',text:'New owner answer'}]);
 const document=cache.update({...partial,profile:'two',intelligentSurfaceID:'replacement-document',items:[]}).snapshots[0];assert.deepEqual(document.items,[]);
});
