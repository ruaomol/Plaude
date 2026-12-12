import test from 'node:test';
import assert from 'node:assert/strict';
import {HistoryCache} from '../history-cache.mjs';
const snapshot=(sessionID,text='Original')=>({sessionID,mode:'chat',items:[{id:'u',kind:'user',text:'Question'},{id:'r',kind:'assistant',text}],files:{}});
test('revisiting a session retains exact row and snapshot identities',()=>{
 const cache=new HistoryCache();const first=cache.update(snapshot('a')).snapshots[0];cache.update(snapshot('b'));const state=cache.update(snapshot('a'));
 assert.equal(state.selected,'a');assert.equal(state.snapshots.at(-1),first);assert.equal(state.snapshots.at(-1).items[1],first.items[1]);
});
test('partial updates replace only changed rows and explicitly remove edited branches',()=>{
 const cache=new HistoryCache();const first=cache.update(snapshot('a')).snapshots[0];const next=cache.update({sessionID:'a',partialItems:true,itemOrder:['u','r'],items:[{id:'r',kind:'assistant',text:'Next'}]}).snapshots[0];
 assert.equal(next.items[0],first.items[0]);assert.notEqual(next.items[1],first.items[1]);
 const edited=cache.update({sessionID:'a',partialItems:true,itemOrder:['u'],items:[]}).snapshots[0];assert.deepEqual(edited.items.map(x=>x.id),['u']);
});
test('memory and session bounds evict least recently visited histories without dropping active',()=>{
 const cache=new HistoryCache(2,10000);cache.update(snapshot('a'));cache.update(snapshot('b'));cache.update(snapshot('a'));assert.deepEqual(cache.update(snapshot('c')).snapshots.map(x=>x.sessionID),['a','c']);
 const bounded=new HistoryCache(3,600);bounded.update(snapshot('a','a'.repeat(100)));const current=bounded.update(snapshot('b','b'.repeat(1000)));assert.deepEqual(current.snapshots.map(x=>x.sessionID),['b']);
});
