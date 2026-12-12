import test from 'node:test';
import assert from 'node:assert/strict';
import {botAvatarLanes,botAvatarPoint,BotAvatarHandoff} from '../bot-avatar-position.mjs';
import {botLanes} from '../bot-thread-model.mjs';

test('a new turn transfers the colleague portrait instead of leaving a historical copy',()=>{
 const actor={id:'a',name:'Plaude'},items=[{id:'u1',kind:'user'},{id:'a1',kind:'assistant',text:'Hello'},{id:'u2',kind:'user'}];
 const lanes=botLanes({items,busy:true,botParticipants:[actor]});
 const seats=botAvatarLanes(lanes);
 assert.equal(seats.size,1);assert.equal(seats.get('a'),'reply:u2');
 const room=botLanes({room:true,bots:[actor,{id:'b',name:'Peer'}],items:[...items,{id:'b1',kind:'assistant',botID:'b'},{id:'a2',kind:'assistant',botID:'a'}]});
 const groupSeats=botAvatarLanes(room);assert.equal(groupSeats.get('a'),'reply:a2');assert.equal(groupSeats.get('b'),'reply:b1');
});
test('resize notifications do not cancel a handoff, and streaming follows immediately after it settles',()=>{
 const motion=new BotAvatarHandoff();
 assert.equal(motion.update('session','reply:u1',{x:24,y:200}).travel,false);
 assert.equal(motion.update('session','reply:u2',{x:24,y:350}).travel,true);
 assert.equal(motion.update('session','reply:u2',{x:24,y:350}).travel,true);
 assert.equal(motion.update('session','reply:u2',{x:24,y:380}).travel,true);
 motion.settle();assert.equal(motion.update('session','reply:u2',{x:24,y:400}).travel,false);
 assert.equal(motion.update('other-session','reply:other',{x:24,y:32}).travel,false);
 assert.equal(motion.update('other-session','reply:new',{x:24,y:120},true).travel,false);
});
test('the live anchor uses nested layout coordinates independent of scroll and entrance transforms',()=>{
 const content={},lane={offsetLeft:24,offsetTop:200,offsetParent:content},slot={offsetLeft:0,offsetTop:68,offsetParent:lane};
 assert.deepEqual(botAvatarPoint(slot,content),{x:24,y:268});
 assert.equal(botAvatarPoint(slot,{}),null);
});
test('a new room member does not travel out of another coworker’s previous bubble',()=>{
 const motion=new BotAvatarHandoff();
 motion.update('room','reply:a1',{x:24,y:200},false,'a');
 const waiting=motion.update('room','room-working',{x:24,y:275},false,'b');
 assert.equal(waiting.travel,false);
 const reply=motion.update('room','reply:b1',{x:24,y:380},false,'b');
 assert.equal(reply.travel,true,'Same actor still moves from activity to its own reply');
 const next=motion.update('room','room-working',{x:24,y:420},false,'a');
 motion.settle(reply.generation);
 assert.equal(next.travel,false);
 assert.equal(motion.target.identity,'a');
});
