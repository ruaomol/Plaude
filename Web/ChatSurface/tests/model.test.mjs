import test from 'node:test';
import assert from 'node:assert/strict';
import {groupTurns,projectTurn,visibleActivity,summarize,activityHeading,pageURL,pageURLs,appendedText,safeLink,conversationSegments,voiceTurnSegments,activitySummaryData,turnStatusState,terminalOutputText,splitToolExchange} from '../model.mjs';

const item=(id,kind,other={})=>({id,kind,...other});
test('voice events retain their own native turn boundaries without inventing user speech',()=>{
 const rows=[item('call','notice',{eventKind:'call'}),item('hello','assistant'),item('user','user'),item('ack','assistant'),item('result','notice',{eventKind:'background-result'}),item('report','assistant')];
 const turns=groupTurns(rows);
 assert.deepEqual(turns.map(t=>[t.id,t.user?.id||null,t.items.map(x=>x.id)]),[['call',null,['call','hello']],['user','user',['ack']],['result',null,['result','report']]]);
});
test('terminal details unwrap renderer labels and preserve literal output lines',()=>{
  assert.equal(terminalOutputText('terminal result\n\n- **output:** total 0\ndrwx------@ 9 example staff 288 Oct 21 17:52 .\nvery-long-file-name-1234567890'), 'output: total 0\ndrwx------@ 9 example staff 288 Oct 21 17:52 .\nvery-long-file-name-1234567890');
  assert.equal(terminalOutputText('```sh\npwd\n```'),'```sh\npwd\n```');
  assert.equal(terminalOutputText('plain\n  spacing\n'),'plain\n  spacing');
  const exchange=splitToolExchange('Request\n{"command":"pwd"}\nResponse\n/Users/test');
  assert.equal(exchange.hasExchange,true);assert.equal(exchange.request,'{"command":"pwd"}');
  assert.equal(terminalOutputText('Request\n{"command":"pwd"}\nResponse\n/Users/test'),'/Users/test');
});
test('later activity never moves existing prose into an earlier settled timeline',()=>{
  const rows=[item('th','thought'),item('pre','assistant'),item('tool','tool'),item('answer','assistant')];
  const before=conversationSegments(rows.slice(0,2));
  const after=conversationSegments(rows);
  assert.deepEqual(after.slice(0,2),before);
  assert.deepEqual(after.map(x=>[x.id,x.kind]),[['th','activity'],['pre','response'],['tool','activity'],['answer','response']]);
});
test('source caption adapter counts real paths, completed tools and observed thought time',()=>{
  const rows=[item('th','thought',{timestamp:1000,thoughtEndedAt:9000}),item('a','tool',{toolName:'read_file',toolPath:'/a/SKILL.md'}),item('b','tool',{toolName:'read_file',toolPath:'/a/SKILL.md'}),item('c','tool',{toolName:'read_file',toolPath:'/b/SKILL.md'}),item('d','tool',{toolName:'write_file',pending:true})];
  const active=activitySummaryData(rows,true);
  assert.deepEqual(active.groups,[{category:'read',count:2}]);
  assert.deepEqual(active.thoughts,[{type:'thinking',start_timestamp:1000,stop_timestamp:9000}]);
  assert.deepEqual(activitySummaryData(rows).groups,[{category:'read',count:2},{category:'write',count:1}]);
  assert.deepEqual(activitySummaryData([item('m','tool',{toolName:'memory',memoryAction:'view'}),item('s','tool',{toolName:'read_file',skill:true})]).groups,[{category:'auto_memory_read',count:1},{category:'skill',count:1}]);
  assert.equal(activitySummaryData([item('old','thought')]).thoughts[0].stop_timestamp,undefined);
});
test('one current phase changes from thought to prose, tool, approval and stopping',()=>{
  const thought=item('th','thought',{timestamp:1000});
  const turn=items=>projectTurn({id:'u',items});
  assert.deepEqual(turnStatusState(turn([thought]),{}),{phase:'thinking',label:'Thinking…',startedAt:1000});
  assert.equal(turnStatusState(turn([thought,item('p','assistant',{text:'Answer',timestamp:9000})]),{}).phase,'writing');
  const tool=item('t','tool',{pending:true,timestamp:12000});
  assert.equal(turnStatusState(turn([thought,tool]),{}).phase,'tool');
  assert.equal(turnStatusState(turn([thought,tool]),{awaitingApproval:true}).phase,'approval');
  assert.equal(turnStatusState(turn([thought]),{questions:[{}]}).phase,'question');
  assert.equal(turnStatusState(turn([thought]),{questions:[{}],cancelling:true}).phase,'stopping');
});
test('question boundary stays between its two real activity chapters',()=>{
  const rows=[item('u','user'),item('a','assistant',{text:'I will ask first.'}),item('q','tool',{question:true}),item('t','thought'),item('f','tool',{toolName:'write_file'}),item('r','assistant',{text:'Done.'})];
  const turn=projectTurn(groupTurns(rows)[0]);
  assert.deepEqual(turn.chapters.map(x=>[x.kind,x.items.map(x=>x.id)]),[['activity',['a']],['question',['q']],['activity',['t','f']]]);
  assert.deepEqual(turn.response.map(x=>x.id),['r']);
  assert.equal(new Set([...turn.chapters.flatMap(x=>x.items),...turn.response].map(x=>x.id)).size,5);
});
test('collapsed live timeline retains only the last three tools, without leaking thought text',()=>{
  const rows=[item('a','thought'),...Array.from({length:5},(_,i)=>item('t'+i,'tool')),item('q','tool',{question:true})];
  assert.deepEqual(visibleActivity(rows,false,true).map(x=>x.id),['t2','t3','t4']);
  assert.deepEqual(visibleActivity(rows,false,false),[]);
  assert.equal(visibleActivity(rows,true,false).length,6);
});
test('activity summary counts semantic events and skills rather than concatenating raw tool names',()=>{
  assert.equal(summarize([item('a','tool',{toolName:'write_file'}),item('b','tool',{toolName:'write_file'}),item('s','tool',{toolName:'read_file',skill:true})]),'Created 2 files, loaded a skill');
  assert.equal(summarize(['web_search','web_search','web_extract','terminal'].map((name,i)=>item(String(i),'tool',{toolName:name}))),'Read a page, searched the web, ran a command');
  assert.equal(summarize([item('p','tool',{toolName:'web_extract',subject:'https://github.com/a'}),item('p2','tool',{toolName:'browser_navigate',subject:'https://github.com/b'}),item('s','tool',{toolName:'search_files'}),item('c','tool',{toolName:'terminal'})]),'Read 2 pages, searched files, ran a command');
  assert.equal(activityHeading([], true),'Thinking');
  assert.equal(activityHeading([], false),'Thought process');
  assert.equal(pageURL(item('w','tool',{toolName:'terminal',subject:'curl https://github.com/cathrynlavery/diagram-design'})),null);
  assert.equal(pageURL(item('f','tool',{toolName:'read_file',subject:'pi-agent.nousresearch.com-d36f8af9d6.md'})),null);
  assert.equal(pageURL(item('p','tool',{toolName:'web_extract',webURL:'https://github.com/actual',detail:'https://wrong.example'})).href,'https://github.com/actual');
  const batch=item('batch','tool',{toolName:'web_extract',webURLs:['https://github.com/one','https://example.com/two','https://github.com/one'],webURL:'https://github.com/one'});
  assert.deepEqual(pageURLs(batch).map(x=>x.host),['github.com','example.com']);
  assert.equal(summarize([batch]),'Read 2 pages');
});
test('streaming append preserves old Unicode text and distinguishes a markdown rewrite',()=>{
  assert.deepEqual(appendedText('你好🙂','你好🙂，世界'),{replace:false,text:'，世界'});
  assert.deepEqual(appendedText('**Hi','Hi'),{replace:true,text:'Hi'});
  assert.deepEqual(appendedText('same','same'),{replace:false,text:''});
});
test('untrusted markdown cannot navigate native file, script or custom schemes',()=>{
  for(const value of ['javascript:alert(1)','file:///etc/passwd','plaude-chat://reference/sources/sheet-original.mjs','data:text/html,test','relative/path'])assert.equal(safeLink(value),null);
  assert.equal(safeLink('https://example.com/test'),'https://example.com/test');
});

test('Code retains narration, real tools and questions in order in every display mode',async()=>{
  const {codeRows}=await import('../model.mjs');
  const rows=[item('a','assistant'),item('t','tool'),item('th','thought'),item('q','tool',{question:true}),item('r','assistant')];
  assert.deepEqual(codeRows(rows).map(x=>x.id),['a','t','q','r']);
  assert.deepEqual(codeRows(rows,'thinking').map(x=>x.id),['a','t','th','q','r']);
  assert.deepEqual(codeRows(rows,'verbose').map(x=>x.id),['a','t','th','q','r']);
});
test('Code working phase prioritizes actionable waits and stopping over old thinking',async()=>{
  const {codeWorkingLabel}=await import('../model.mjs');
  assert.equal(codeWorkingLabel({elapsed:60,thinking:true,question:true}),'Waiting for your answer…');
  assert.equal(codeWorkingLabel({tool:true,approval:true}),'Waiting for your approval…');
  assert.equal(codeWorkingLabel({question:true,cancelling:true}),'Stopping…');
  assert.equal(codeWorkingLabel({submitting:true}),'Starting session…');
  assert.equal(codeWorkingLabel({tool:true}),'Running tools…');
  assert.equal(codeWorkingLabel({thinking:true,elapsed:15}),'Still thinking…');
  assert.equal(codeWorkingLabel({thinking:true,elapsed:30}),'Thinking more…');
  assert.equal(codeWorkingLabel({thinking:true,elapsed:45}),'Thinking some more…');
  assert.equal(codeWorkingLabel({thinking:true,elapsed:60}),'Almost done thinking…');
});
test('live token approximation ignores tool output and cannot mistake context usage for generation',async()=>{
  const {streamingTokenEstimate}=await import('../model.mjs');
  assert.equal(streamingTokenEstimate([item('u','user',{text:'A'.repeat(4000)}),item('t','tool',{text:'B'.repeat(4000)})]),0);
  assert.equal(streamingTokenEstimate([item('r','assistant',{text:'你好abcd'}),item('th','thought',{text:'思考'})]),5);
});

test('percent-encoded local links resolve only to files already registered by native code',async()=>{
  const {linkedFile}=await import('../model.mjs');
  const files=[{id:'allowed',name:'test.html',path:'/Users/test/Application Support/test.html',href:'file:///Users/test/Application%20Support/test.html'}];
  assert.equal(linkedFile('file:///Users/test/Application%20Support/test.html',files)?.id,'allowed');
  assert.equal(linkedFile('./test.html',files)?.id,'allowed');
  assert.equal(linkedFile('file:///etc/passwd',files),undefined);
  assert.equal(linkedFile('file://evil.invalid/Users/test/Application%20Support/test.html',files),undefined);
  assert.equal(linkedFile('javascript:alert(1)',files),undefined);
  const outputs=[{id:'chinese',name:'成果说明.txt',path:'output/成果说明.txt'}];
  assert.equal(linkedFile(encodeURI('output/成果说明.txt'),outputs)?.id,'chinese');
  assert.equal(linkedFile(encodeURI('output/另一份文件.txt'),outputs),undefined);
  assert.equal(linkedFile('https://example.test/'+encodeURI('output/成果说明.txt'),outputs),undefined);
  assert.equal(linkedFile('output/%invalid.txt',outputs),undefined);
});

test('live voice receipts follow their spoken acknowledgement without moving ordinary tools',()=>{
 const tool={id:'read',kind:'activity',items:[item('read','tool')]},handoff={id:'task',kind:'widget',items:[item('task','tool',{widget:{type:'background_tasks'}})]},answer={id:'ack',kind:'response',items:[item('ack','assistant')]};
 assert.deepEqual(voiceTurnSegments([tool,handoff,answer]).map(s=>s.id),['read','ack','task']);
 const ordinary=[tool,answer];assert.equal(voiceTurnSegments(ordinary),ordinary);
});
