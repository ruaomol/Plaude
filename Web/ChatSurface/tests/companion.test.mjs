import test from 'node:test';
import assert from 'node:assert/strict';
import {companionTool,companionThought,companionUsage,appendTranslationRows,assignReplyUsage} from '../companion-protocol.mjs';
test('Pi tools retain original names while upstream models derive file/command summaries',()=>{
  const terminal=companionTool({toolName:'terminal',request:'{"command":"echo hello"}',id:'rpc-owned'});
  assert.equal(terminal.variant,'bash');assert.equal(terminal.summary,'echo hello');assert.equal(terminal.toolName,'terminal');assert.equal(terminal.id,'rpc-owned');
  const unknown=companionTool({toolName:'mcp__custom__action',request:'{"query":"literal user data"}'});
  assert.equal(unknown.variant,'others');assert.equal(unknown.summary,'literal user data');
  assert.equal(companionTool({toolName:'read_file',request:'{"path":"/tmp/a.md"}'}).variant,'read');
});
test('usage belongs to the final reply in each native turn, across interleaved tools',()=>{
  const items=[{id:'u1',kind:'user'},{id:'a1a',kind:'assistant',text:'开始'},{id:'tool',kind:'tool'},{id:'a1b',kind:'assistant',text:'完成'},{id:'u2',kind:'user'},{id:'a2',kind:'assistant',text:'你好'}];
  const samples=[{inputTokens:100,outputTokens:20},{inputTokens:200,outputTokens:30}];
  const rows=assignReplyUsage(items,samples);
  assert.equal(rows[1].usage,undefined);assert.equal(rows[3].usage,samples[0]);assert.equal(rows[5].usage,samples[1]);assert.equal(items[3].usage,undefined);
  assert.equal(assignReplyUsage(items,[samples[1]])[3].usage,undefined);
});
test('image translation preserves its native preview and stays outside conversation history',()=>{
  const images=[{id:'native-image',src:'plaude-chat://companion-image/image?generation=owned'}];
  const rows=appendTranslationRows([],[{id:'visual',source:'截图翻译',images,text:'Translated',running:false}]);
  assert.equal(rows[0].images,images);assert.equal(rows[0].ephemeral,true);assert.equal(rows[1].ephemeral,true);
});
test('reasoning and native usage adapt without double counting cached input',()=>{
  assert.equal(companionThought({text:'**已完成标题**\n下一段尚未结束',pending:true}),'已完成标题');
  assert.equal(companionUsage({inputTokens:1200,outputTokens:100}),'1.3K');
  assert.equal(companionUsage({}),'');
});
test('translation display rows do not mutate authoritative conversation items',()=>{
  const history=Object.freeze([Object.freeze({id:'user',kind:'user',text:'原对话'})]);
  const rows=appendTranslationRows(history,[{id:'translation',source:'Hello',text:'你好',running:false}]);
  assert.equal(history.length,1);assert.equal(rows.length,3);assert.equal(rows[1].ephemeral,true);assert.equal(rows[2].ephemeral,true);assert.equal(rows[0],history[0]);
});
