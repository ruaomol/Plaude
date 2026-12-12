import test from 'node:test';
import assert from 'node:assert/strict';
import {BotThreadArrival} from '../bot-thread-arrival.mjs';
import {BotAvatarHandoff} from '../bot-avatar-position.mjs';
test('history hydration never enters, new ids enter once and streaming does not replay',()=>{
 const state=new BotThreadArrival();
 assert.equal(state.update('a',[],true).size,0);
 assert.equal(state.update('a',['old'],false).size,0);
 assert.deepEqual([...state.update('a',['old','user','reply'])],['user','reply']);
 assert.equal(state.update('a',['old','user','reply']).size,0);
 assert.equal(state.update('b',['restored']).size,0);
 assert.equal(state.update('a',['old','user','reply']).size,0);
});
test('completion from an interrupted avatar flight cannot settle its new destination',()=>{
 const actor=new BotAvatarHandoff();actor.update('a','reply-1',{x:0,y:0});
 const old=actor.update('a','reply-2',{x:0,y:100});
 const next=actor.update('a','reply-3',{x:0,y:200});
 actor.settle(old.generation);assert.equal(actor.moving,true);
 actor.settle(next.generation);assert.equal(actor.moving,false);
});

test('record entrance belongs to its completion, once per visit, without replaying restored history',()=>{
 const state=new BotThreadArrival();
 assert.equal(state.update('visit',['historic-record']).size,0);
 assert.equal(state.update('visit',['historic-record']).size,0);
 assert.deepEqual([...state.update('visit',['historic-record','just-completed'])],['just-completed']);
 assert.equal(state.update('visit',['historic-record','just-completed']).size,0);
 assert.equal(state.update('visit',['historic-record']).size,0);
 assert.equal(state.update('visit',['historic-record','just-completed']).size,0);
 assert.equal(state.update('other-visit',['historic-record','just-completed']).size,0);
});
