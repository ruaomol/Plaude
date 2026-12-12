import test from 'node:test';
import assert from 'node:assert/strict';
import {conversationSegments} from '../model.mjs';
import {dotRows,dotWorkCaption} from '../dot-rows.mjs';

const thought={id:'think',kind:'thought',text:'Read the notes.'};
const reply={id:'a1',kind:'assistant',text:'Here is the **answer**.'};
const tool={id:'t1',kind:'tool',toolName:'read_file',pending:true};
const rows=(items,active=true,phase='thinking')=>dotRows(conversationSegments(items),active,phase);

test('Duet has one wait cell until actual text arrives, including empty and hidden blocks',()=>{
 const start=rows([]),thinking=rows([thought]),working=rows([thought,{...reply,text:''},{id:'ctl',kind:'control'},tool]);
 assert.deepEqual(start,[{kind:'work',key:'work/',items:[],live:true,quiet:false}]);
 assert.equal(start[0].key,thinking[0].key);
 assert.equal(working[0].key,start[0].key);
 assert.equal(working.length,1);
 assert.deepEqual(working[0].items,[thought,tool]);
 const streaming=rows([thought,reply]);
 assert.equal(streaming[0].quiet,true);
 assert.equal(streaming[1].live,true);
 assert.equal(streaming[1].item,reply);
 const later=rows([thought,reply,tool]);
 assert.equal(later[1].key,streaming[1].key);
 assert.equal(later[2].live,true);
 assert.notEqual(later[0].key,later[2].key);
 assert.equal(rows([thought,tool,reply],false)[0].quiet,false);
});

test('Duet suppresses typing while blocked and keeps questions and widgets outside work details',()=>{
 for(const phase of ['question','approval','stopping']){
   assert.deepEqual(rows([],true,phase),[]);
   assert.equal(rows([tool],true,phase).some(r=>r.live),false);
 }
 const question={...tool,id:'q',question:true},widget={...tool,id:'skills',widget:{type:'skills'}};
 const blocks=rows([thought,question,widget,tool,reply,{...reply,id:'a2'}],false);
 assert.deepEqual(blocks.map(b=>b.kind),['work','question','widget','work','assistant','assistant']);
 assert.equal(blocks[1].item,question);
 assert.equal(blocks[2].item,widget);
 assert.equal(blocks[4].below,true);
 assert.equal(blocks[5].above,true);
 assert.equal(blocks[4].above,false);
 assert.ok(blocks.every(b=>!b.live));
 assert.equal(new Set(blocks.map(b=>b.key)).size,blocks.length);
});

test('Duet native work copy follows currently pending tools and locale',()=>{
 assert.equal(dotWorkCaption([thought],'en-US'),'Thinking it through');
 assert.equal(dotWorkCaption([tool],'zh-CN'),'正在读取');
 assert.equal(dotWorkCaption([{...tool,toolName:'web_search'}],'ja-JP'),'検索中');
 assert.equal(dotWorkCaption([{...tool,toolName:'patch'}],'en-US'),'Writing');
 assert.equal(dotWorkCaption([{...tool,pending:false}],'zh-CN'),'正在仔细思考');
});

test('Duet maps Pi native task, file and skill events to original work captions',()=>{
 const task={...tool,id:'task',toolName:'start_background_task'};
 assert.equal(dotWorkCaption([tool,task],'zh-CN'),'正在启动任务');
 assert.equal(dotWorkCaption([tool,{...task,pending:false}],'en-US'),'Reading');
 for (const toolName of ['list_directory','browser_get_page','skill_read','skill_view','read_skill']) {
   assert.equal(dotWorkCaption([{...tool,toolName}],'ja-JP'),'読み取り中');
 }
 assert.equal(dotWorkCaption([{...tool,toolName:'unknown'}],'en-US'),'Working on it');
});
