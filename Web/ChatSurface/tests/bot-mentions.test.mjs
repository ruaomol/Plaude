import test from 'node:test';
import assert from 'node:assert/strict';
import {botMentionParts,botMentions,friendlyRoomMentions} from '../bot-mentions.mjs';

const bots=[{id:'clx-a',name:'Plaude'},{id:'clx-b',name:'小橙'}];
test('coworker references bind to native identities and preserve surrounding prose',()=>{
 const parts=botMentionParts('和 @clx-b 协作，Plaude 来检查。',bots);
 assert.deepEqual(parts.filter(p=>p.id).map(p=>p.id),['clx-b','clx-a']);
 assert.equal(parts.map(p=>p.text).join(''),'和 clx-b 协作，Plaude 来检查。');
 assert.equal(botMentionParts('NotPlaude and Plaudeish',bots).filter(p=>p.id).length,0);
 assert.equal(botMentionParts('联系 @陌生人',bots).filter(p=>p.id).length,0);
 const ambiguous=[{id:'one',name:'小橙'},{id:'two',name:'小橙'}];
 assert.equal(botMentionParts('小橙 @one',ambiguous).filter(p=>p.id).length,1);
});
test('mentions cannot turn code, URLs, math or model HTML into native actions',()=>{
 const untouched=['code','inlineCode','link','linkReference','image','html','math','inlineMath'].map(type=>({type,value:'@clx-b',children:[{type:'text',value:'@clx-b'}]}));
 const tree={type:'root',children:[{type:'paragraph',children:[{type:'text',value:'请 @clx-b 帮忙'}]},...structuredClone(untouched)]};
 botMentions({bots})(tree);
 assert.equal(tree.children[0].children[1].data.hProperties.botId,'clx-b');
 assert.deepEqual(tree.children.slice(1),untouched);
 botMentions({bots})(tree); // Stream reparsing must not wrap an existing chip.
 assert.equal(tree.children[0].children.filter(n=>n.type==='botMention').length,1);
});
test('room references distinguish explicit mentions from names appearing in ordinary prose',()=>{
 const coworkers=[{id:'clx-a',name:'墨白'},{id:'clx-a-peer',name:'青岚'}];
 const source='请 @clx-a-peer发言，墨白记录，@clx-a 跟进。';
 assert.equal(friendlyRoomMentions(source,coworkers),'请 @青岚发言，墨白记录，@墨白 跟进。');
 const parts=botMentionParts(source,coworkers,'clx-a',true);
 assert.deepEqual(parts.filter(p=>p.id).map(p=>p.id),['clx-a-peer']);
 assert.ok(parts.some(p=>p.text==='@墨白'));
 assert.deepEqual(botMentionParts('@CLX-A-PEER 请发言', [...coworkers,{id:'other',name:'clx-a-peer'}], '', true).filter(p=>p.id).map(p=>p.id),['clx-a-peer']);
 assert.equal(friendlyRoomMentions('https://example.org/@clx-a-peer and mail@clx-a',coworkers),'https://example.org/@clx-a-peer and mail@clx-a');
});
