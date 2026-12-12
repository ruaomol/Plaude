import test from 'node:test';
import assert from 'node:assert/strict';
import {botUserAccent} from '../bot-thread-theme.mjs';
import {COLORS} from '../bot-appearance-model.mjs';

test('direct human bubbles follow the canonical owner rather than an active coworker',()=>{
 const peer={id:'peer',sessionID:'other',avatarColor:'magenta'},owner={id:'owner',sessionID:'selected',avatarColor:'sage'};
 assert.equal(botUserAccent({sessionID:'selected',bots:[peer,owner],botParticipants:[peer]}),COLORS.sage);
 assert.equal(botUserAccent({owner:{...owner,avatarColor:'blue'},bots:[owner],botParticipants:[peer]}),COLORS.blue);
 for(const avatarColor of Object.keys(COLORS))assert.equal(botUserAccent({owner:{avatarColor}}),COLORS[avatarColor]);
 assert.equal(botUserAccent({owner:{avatarColor:'invalid'}}),COLORS.clay);
});
test('rooms always use the official Claude spark orange independently of their members',()=>{
 assert.equal(botUserAccent({room:true,owner:{avatarColor:'blue'},bots:[{avatarColor:'green'}]}),'#D97757');
 assert.equal(botUserAccent({room:true,bots:[]}),'#D97757');
});
