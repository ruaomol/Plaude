import test from 'node:test';
import assert from 'node:assert/strict';
import {turnNavigationItems,readingTurn,turnNavigationWindow,turnPreviewTitle,clampTurnPreviewCenter} from '../turn-navigation.mjs';
import {projectCodeSidebar} from '../sidebar-model.mjs';
test('turn anchors follow actual human messages with stable IDs and concise previews',()=>{
 const items=turnNavigationItems([{id:'orphan',user:null},{id:'u1',user:{text:'  What\n changed?  '},response:[{kind:'assistant',text:'Here is the answer.'}]},{id:'u2',user:{text:''}}]);
 assert.deepEqual(items,[{id:'u1',index:1,label:'What changed?',summary:'Here is the answer.'},{id:'u2',index:2,label:'附件消息'}]);
 assert.equal(readingTurn([{id:'u1',top:20},{id:'u2',top:300}],250),'u2');
 assert.equal(readingTurn([{id:'u1',top:20},{id:'u2',top:300}],100),'u1');
});
test('turn preview avoids repeating the turn index already shown in its heading',()=>{
 assert.equal(turnPreviewTitle('第 11 轮：先看看项目里的会话列表'),'先看看项目里的会话列表');
 assert.equal(turnPreviewTitle('第11轮: 检查长对话'),'检查长对话');
 assert.equal(turnPreviewTitle('附件消息'),'附件消息');
});
test('turn preview follows the hovered marker and clamps only at viewport edges',()=>{
 assert.equal(clampTurnPreviewCenter(121,0,338,134),121);
 assert.equal(clampTurnPreviewCenter(16,0,338,134),79);
 assert.equal(clampTurnPreviewCenter(320,0,338,134),259);
 assert.equal(clampTurnPreviewCenter(80,20,120,140),80);
});
test('Code grouping keeps daily chats available alongside real project workspaces',()=>{
 const rows=[{id:'a',title:'A',type:'code',project:'/one',projectName:'one',pinned:false,updatedAt:10},{id:'b',title:'B',type:'code',project:'/two',projectName:'two',pinned:true,updatedAt:20},{id:'c',title:'C',type:'code',project:'/one',projectName:'one',pinned:true,updatedAt:30},{id:'d',title:'D',type:'code',project:'',updatedAt:40},{id:'everyday-chat',title:'Daily chat',type:'chat',project:'',updatedAt:50}];
 const groups=projectCodeSidebar(rows,[{path:'/empty',name:'empty'}]);
 assert.deepEqual(groups.find(g=>g.id==='/one').rows.map(r=>r.id),['c','a']);
 assert.deepEqual(groups.find(g=>g.id==='/two').rows.map(r=>r.id),['b']);
 assert.equal(groups[0].labelKey,'日常');
 assert.deepEqual(groups.find(g=>g.id==='daily').rows.map(r=>r.id),['everyday-chat']);
 assert.deepEqual(groups.find(g=>g.id==='code-history').rows.map(r=>r.id),['d']);
 assert.equal(groups.find(g=>g.id==='/empty').rows.length,0);
});

test('long histories have a bounded rail while every turn remains reachable',()=>{
 const items=Array.from({length:500},(_,i)=>({id:String(i)}));
 for(let i=0;i<items.length;i++){const window=turnNavigationWindow(items,i);assert.equal(window.items.length,13);assert.ok(window.items.some(item=>item.id===String(i)));}
 assert.equal(turnNavigationWindow(items,499).items.at(-1).id,'499');
});
