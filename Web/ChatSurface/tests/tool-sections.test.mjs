import test from 'node:test';
import assert from 'node:assert/strict';
import {toolDetailSections,fencedCode} from '../model.mjs';

// Tool payloads follow the desktop renderer: Request/Response become titled code
// blocks, so the projection has to hand the view clean, fenced-safe text.
test('bash details project a pretty JSON request and a literal response',()=>{
  const sections=toolDetailSections({
    toolName:'terminal',
    command:'ls -la',
    request:'{"command":"ls -la","description":"List"}',
    detail:'terminal result\n\n- **output:** total 0\ndrwx------@ 9 example staff 288 .\n\n- **exit_code:** 0'
  },'bash');
  assert.deepEqual(sections.map(s=>[s.id,s.title,s.language]),[['request','Request','json'],['response','Response','']]);
  assert.equal(sections[0].text,'{"command":"ls -la","description":"List"}');
  assert.equal(sections[1].text,'output: total 0\ndrwx------@ 9 example staff 288 .\n\nexit_code: 0');
});
test('an inline Request/Response exchange still produces both sections',()=>{
  const sections=toolDetailSections({toolName:'read_file',detail:'Request\n{\n  "path": "a.md"\n}\nResponse\ndifferent 10395 vs 6921'});
  assert.deepEqual(sections.map(s=>s.id),['request','response']);
  assert.equal(sections[0].language,'json');
  assert.equal(sections[1].text,'different 10395 vs 6921');
});
test('python payloads use Code/Result titles and keep the source untouched',()=>{
  const sections=toolDetailSections({toolName:'execute_code',command:'print("hi")\n',detail:'terminal result\n\nhi'},'code');
  assert.deepEqual(sections.map(s=>[s.title,s.language]),[['Code','python'],['Result','']]);
  assert.equal(sections[0].text,'print("hi")');
});
test('JSON results stay highlighted instead of turning into plain text',()=>{
  const sections=toolDetailSections({toolName:'todo',request:'{"todos":[]}',detail:'{"count":2,"items":["a","b"]}'});
  assert.equal(sections[1].language,'json');
  assert.equal(sections[1].text,'{"count":2,"items":["a","b"]}');
});
test('a fence never closes early on backticks inside the payload',()=>{
  const text='echo ```\necho `x`';
  const fenced=fencedCode(text,'bash');
  assert.ok(fenced.startsWith('````bash\n'));
  assert.ok(fenced.endsWith('\n````'));
  assert.equal(toolDetailSections({detail:'Request\n{"a":1}\nResponse\n```\nnested\n```'})[1].text,'```\nnested\n```');
});
test('generic tool output remains literal, including Markdown, paths and protocol-like lines',()=>{
  const body='✅ patch completed for\n`/Users/example/Identity.md`\n\n- **output:** exact text\nRequest\nordinary document content\nResponse\nnot a protocol envelope';
  const sections=toolDetailSections({toolName:'patch',request:'{"path":"Identity.md"}',detail:body});
  assert.equal(sections[1].text,body);
  assert.equal(sections[1].language,'');
});
test('JSON tokens keep large integers and precision exactly as received',()=>{
  const raw='{"id":9007199254740993,"value":1.0000000000000001,"limit":1e1000}';
  assert.equal(toolDetailSections({detail:raw})[0].text,raw);
});
test('unknown tools and failed calls receive the same literal detail path',()=>{
  assert.equal(toolDetailSections({toolName:'mcp__future__tool',detail:'<script>literal</script>'})[0].text,'<script>literal</script>');
  assert.deepEqual(toolDetailSections({status:'failed',detail:'Permission denied'})[0],{id:'response',title:'Error',language:'',text:'Permission denied',error:true});
});
test('missing output yields only the sections that exist',()=>{
  assert.deepEqual(toolDetailSections({request:'{"path":"a"}',detail:''}).map(s=>s.id),['request']);
  assert.deepEqual(toolDetailSections({detail:''}),[]);
});
