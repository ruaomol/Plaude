import test from 'node:test';
import assert from 'node:assert/strict';
import {botLanes,botPhase,botReplyPresentation,botRoomItems,botRoomNoticePresentation} from '../bot-thread-model.mjs';
import {operationalMessageOrigin} from '../operational-message.mjs';

const a={id:'a',name:'A'},b={id:'b',name:'B'},user={id:'native-user-1',kind:'user',text:'Build an alarm.'};
test('system operation bubbles require native origin and preserve the input turn boundary',()=>{
 const text='System sent this to the group.';
 const rows=[
  {id:'room-created',kind:'notice',nativeEventKind:'room.created',botOperationalOrigin:'group_create',text},
  {id:'typed',kind:'message',human:true,text},
  {id:'group-start',kind:'message',nativeEventKind:'message.user',botOperationalOrigin:'group_create',text},
  {id:'voice-task',kind:'message',human:true,botOperationalOrigin:'voice_work',text},
  {id:'sidebar-work',kind:'message',human:true,botOperationalOrigin:'collaboration',text},
  {id:'assistant',kind:'message',nativeEventKind:'message.member',botID:'a',botOperationalOrigin:'collaboration',text},
  {id:'unrecognized',kind:'message',human:true,botOperationalOrigin:'system',text},
  {id:'failure',kind:'notice',nativeEventKind:'turn.failed',botOperationalOrigin:'voice_work',text}
 ];
 const lanes=botLanes({room:true,bots:[a],items:botRoomItems(rows)});
 assert.deepEqual(lanes.map(lane=>lane.operationalOrigin??(lane.human?'human':lane.system?'notice':'assistant')),
  ['notice','human','group_create','voice_work','collaboration','assistant','human','notice']);
 assert.equal(lanes.find(lane=>lane.id==='reply:assistant').actor,a);
 assert.deepEqual(lanes.filter(lane=>lane.operationalOrigin).map(lane=>lane.items[0].id),['group-start','voice-task','sidebar-work']);
 const input={id:'native-start',kind:'user',botOperationalOrigin:'voice_work',text},output={id:'reply',kind:'assistant',text};
 const canonical=botLanes({busy:true,owner:a,items:[user,{id:'earlier-answer',kind:'assistant',text},input,output]});
 assert.equal(canonical.at(-1).turnID,input.id);
 assert.equal(canonical.at(-1).turnActive,true);
 assert.equal(canonical[1].turnActive,undefined);
 assert.equal(operationalMessageOrigin({...input,botIncoming:true}),undefined);
 assert.equal(operationalMessageOrigin({...input,kind:'tool',human:true}),undefined);
 assert.equal(operationalMessageOrigin({id:'voice:like-a-request',kind:'user',text}),undefined);
});
test('native stream keeps one reply lane from initial thought through tools and prose',()=>{
 const base={busy:true,botParticipants:[a],items:[user]};
 const pending=botLanes(base).at(-1);
 for(const item of [{id:'thought',kind:'thought',text:'Plan'},{id:'tool',kind:'tool',pending:true,widget:{action:'create'}},{id:'reply',kind:'assistant',text:'Working'}]){
  const lane=botLanes({...base,items:[user,item]}).at(-1);
  assert.equal(lane.id,pending.id);assert.equal(lane.actor.id,'a');assert.equal(lane.items[0].id,item.id);
 }
 const creation=botLanes({...base,items:[user,{id:'tool',kind:'tool',pending:true,widget:{action:'create'}}]}).at(-1);
 assert.equal(botPhase(base,creation),'spawning');
});
test('only real native group participants become active, and notices acquire no identity',()=>{
 const s={room:true,busy:true,bots:[a,b],workState:'running',workMemberID:'b',items:[user,{id:'message-a',kind:'assistant',botID:'a',text:'Please review.'}]};
 const lanes=botLanes(s);assert.equal(lanes.at(-1).actor.id,'b');assert.deepEqual(lanes.at(-1).participants,[b]);assert.equal(botPhase(s,lanes.at(-1)),'running');
 const settled=botLanes({...s,busy:false,workState:undefined,workMemberID:undefined,items:[...s.items,{id:'notice',kind:'notice',text:'The turn was cancelled.'}]});
 assert.equal(settled.at(-1).system,true);assert.equal(settled.at(-1).actor,undefined);assert.ok(!settled.some(l=>l.active));
});

test('real room activity is separate from sent prose and stays stable across native phase changes',()=>{
 const message={id:'already-sent',kind:'assistant',botID:'a',taskID:'task-a',executionGeneration:2,text:'My prior response'};
 const base={room:true,busy:true,bots:[a,b],items:[user,message]};
 const laneFor=other=>botLanes({...base,...other}).at(-1);
 const unknown=laneFor({botParticipants:[a],workMemberID:'not-on-the-roster'});
 assert.equal(unknown.actor,undefined);
 assert.equal(unknown.phase,'collaborating');
 for(const workState of ['queued','running','approval','stopping']){
  const lanes=botLanes({...base,workState,workMemberID:'a',workTaskID:'task-b'});
  const [reply,work]=lanes.slice(-2);
  assert.equal(reply.active,undefined,'Settled prose must not look streaming');
  assert.equal(reply.items[0],message);
  assert.equal(work.id,unknown.id);
  assert.equal(work.taskID,'task-b');
  assert.equal(work.phase,workState);
  assert.deepEqual(work.participants,[a]);
  assert.deepEqual(work.items,[]);
 }
 assert.equal(laneFor({busy:false,waitingApproval:true}).phase,'approval');
 assert.equal(laneFor({stopping:true,waitingApproval:true}).phase,'stopping');
});

test('the same member gets distinct bubbles for different room executions',()=>{
 const message={id:'a1',kind:'assistant',botID:'a',taskID:'task-a',executionGeneration:2,text:'First response'};
 const lanes=botLanes({room:true,bots:[a,b],items:[user,message,
  {...message,id:'a2',executionGeneration:3,text:'Second response'},
  {...message,id:'a3',taskID:'another-task',executionGeneration:3,text:'Third response'}]});
 assert.deepEqual(lanes.filter(lane=>!lane.human).map(lane=>lane.items.map(item=>item.id)),[['a1'],['a2'],['a3']]);
});

test('a completed reply retains the native answer and collects intermediate narration, thoughts and tools',()=>{
 const items=[{id:'think-1',kind:'thought',text:'Plan'},{id:'intro',kind:'assistant',text:'I will check the roster.'},
  {id:'skill',kind:'tool',label:'Skill loaded',status:'completed'}, {id:'think-2',kind:'thought',text:'Choose a role'},
  {id:'progress',kind:'assistant',text:'I will create the colleague.'},{id:'create',kind:'tool',status:'completed'},
  {id:'answer',kind:'assistant',text:'Your colleague is ready.'}];
 const result=botReplyPresentation({items});
 assert.deepEqual(result.visible.map(i=>i.id),['answer']);
 assert.deepEqual(result.records.map(i=>i.id),items.slice(0,-1).map(i=>i.id));
 assert.equal(result.answer[0],items.at(-1));assert.equal(result.hasFailures,false);
 assert.equal(items.length,7,'Presentation must not remove stored events');
});
test('live prose appears immediately, then recedes only after an actual later process event',()=>{
 const first={id:'first',kind:'assistant',text:'I can help.'};
 assert.deepEqual(botReplyPresentation({active:true,items:[first]}).visible,[first]);
 const call={id:'call',kind:'tool',pending:true};
 const working=botReplyPresentation({active:true,items:[first,call]});
 assert.equal(working.visible.length,0);assert.equal(working.records[0],first);
 const answer={id:'answer',kind:'assistant',text:'H'};
 assert.deepEqual(botReplyPresentation({active:true,items:[first,call,answer]}).visible,[answer]);
 assert.equal(botReplyPresentation({items:[first]}).records.length,0);
});
test('real collaboration, results and notices stay conversational while answered forms move into the record',()=>{
 const handoff={id:'handoff',kind:'tool',widget:{type:'bot_collaboration',action:'message',acknowledged:true}},tasks={id:'tasks',kind:'tool',widget:{type:'background_tasks'}},
  skills={id:'skills',kind:'tool',widget:{type:'skills',skills:[{name:'design'}]}},form={id:'question',kind:'tool',question:true},
  rich={id:'interactive',kind:'assistant',text:'Interactive result',intelligentPrograms:{0:{programID:'native-ui'}}},
  image={id:'image',kind:'assistant',attachments:[{id:'file'}]},notice={id:'notice',kind:'notice',text:'Cancelled'},end={id:'end',kind:'tool'};
 const result=botReplyPresentation({items:[handoff,tasks,skills,form,rich,image,notice,end]});
 assert.deepEqual(result.visible,[handoff,tasks,skills,rich,image,notice]);
 assert.ok(result.records.includes(form));assert.ok(result.records.includes(handoff));
 assert.ok(!result.records.includes(rich));assert.ok(!result.records.includes(notice));
 assert.equal(result.answer.length,0,'The copy action must use the same final-answer boundary as native');
});
test('failure markers come from tool status and layout keys ignore streaming deltas',()=>{
 const reply={id:'answer',kind:'assistant',text:'A failed experiment can be useful.'};
 assert.equal(botReplyPresentation({items:[reply]}).hasFailures,false);
 const failed={id:'failed',kind:'tool',status:'failed'};
 assert.equal(botReplyPresentation({items:[failed,reply]}).hasFailures,true);
 assert.equal(botReplyPresentation({items:[failed,reply]}).signature,botReplyPresentation({items:[{...failed,status:'completed'},{...reply,text:'More text'}]}).signature);
});

test('native handoffs keep their actual introduction and response without keyword matching',()=>{
 const items=[{id:'debug-intro',kind:'assistant',text:'Checking a schema.'},{id:'describe',kind:'tool'},
  {id:'intro',kind:'assistant',text:'我去和同事打个招呼。'},{id:'thought',kind:'thought',text:'Prepare routing'},
  {id:'send',kind:'tool',widget:{type:'bot_collaboration',action:'message',acknowledged:true}},
  {id:'sent',kind:'assistant',text:'消息已经发给同事了。'},
  {id:'memory',kind:'tool',widget:{type:'bot_collaboration',action:'memory'}},
  {id:'update',kind:'tool',widget:{type:'bot_collaboration',action:'update'}},
  {id:'answer',kind:'assistant',text:'有新回复时再告诉你。'}];
 const result=botReplyPresentation({items});
 assert.deepEqual(result.visible.map(i=>i.id),['intro','send','sent','answer']);
 assert.ok(result.records.includes(items[0]));assert.ok(!result.records.includes(items[2]));
 assert.equal(result.answer[0],items.at(-1));
 const ordinary=items.map(item=>item.id==='send'?{...item,widget:undefined}:item);
 assert.deepEqual(botReplyPresentation({items:ordinary}).visible.map(i=>i.id),['answer']);
});

test('work records wait for native completion through thinking, tools and all streamed text',()=>{
 const thought={id:'thought',kind:'thought',text:'Inspect'},tool={id:'tool',kind:'tool',pending:true},answer={id:'answer',kind:'assistant',text:'你'};
 for(const items of [[thought],[thought,tool],[thought,{...tool,pending:false,status:'completed'}],[thought,tool,answer],[thought,tool,{...answer,text:'完整回复'}]]){
  const lane=botLanes({busy:true,owner:a,items:[user,...items]}).at(-1),presentation=botReplyPresentation(lane);
  assert.equal(presentation.recordReady,false);
  assert.ok(presentation.records.length>0,'Records are preserved while hidden');
  if(items.at(-1).kind==='assistant')assert.equal(presentation.visible.at(-1).text,items.at(-1).text,'No streaming delay');
 }
 const lane=botLanes({busy:false,owner:a,items:[user,thought,{...tool,pending:false,status:'completed'},answer]}).at(-1);
 assert.equal(botReplyPresentation(lane).recordReady,true);
 assert.equal(botReplyPresentation({items:[{...tool,pending:false,status:'failed'}]}).recordReady,true,'Failed/tool-only terminal turns still expose their real record');
});

test('only live actions and unique verified handoffs enter the reply; every attempt stays reviewable',()=>{
 const dm=(id,widget,pending=false)=>({id,kind:'tool',pending,status:pending?'in_progress':'completed',
  widget:{type:'bot_collaboration',action:'message',...widget}});
 const unknown=dm('missing',{acknowledged:false});
 const ambiguous=dm('ambiguous',{ambiguous:true,acknowledged:false});
 const failed=dm('failed',{failed:true,acknowledged:false});
 const confirmed=dm('sent',{acknowledged:true,receiptID:'delivery:id1'});
 const duplicate=dm('attempt-replayed',{acknowledged:true,receiptID:'delivery:id1'});
 const orphan=dm('old-pending',{},true);
 const answer={id:'answer',kind:'assistant',text:'收到，已经整理好。'};
 const items=[unknown,ambiguous,failed,confirmed,duplicate,orphan,answer];
 const ended=botReplyPresentation({items});
 assert.deepEqual(ended.visible,[confirmed,answer]);
 assert.deepEqual(ended.records,items.slice(0,-1));
 assert.equal(ended.recordReady,true);
 assert.equal(ended.hasFailures,true);
 const active=botReplyPresentation({active:true,items:[unknown,orphan]});
 assert.deepEqual(active.visible,[orphan]);
 assert.equal(active.recordReady,false);
});

test('a verified private exchange remains visible after failure and a later replay does not repeat it',()=>{
 const widget={type:'bot_collaboration',action:'message',privateMessage:true,exchangeAvailable:true,failed:true,phase:'failed',receiptID:'delivery:test'};
 const first={id:'original-call',kind:'tool',widget},replay={id:'replayed-call',kind:'tool',widget},seen=new Set();
 assert.deepEqual(botReplyPresentation({items:[first]},seen).visible,[first]);
 const later=botReplyPresentation({items:[replay]},seen);
 assert.deepEqual(later.visible,[]);
 assert.deepEqual(later.records,[replay]);
 assert.deepEqual(botReplyPresentation({items:[{...first,widget:{...widget,exchangeAvailable:false}}]}).visible,[]);
});

test('room handoffs cannot expose a record from an earlier lane while the same user turn runs',()=>{
 const items=[user,{id:'tool-a',kind:'tool',botID:'a'},{id:'answer-a',kind:'assistant',botID:'a',text:'A'},
  {id:'tool-b',kind:'tool',botID:'b'},{id:'answer-b',kind:'assistant',botID:'b',text:'B'}];
 const live=botLanes({room:true,busy:true,bots:[a,b],botParticipants:[b],items});
 assert.ok(live.filter(l=>!l.human).every(l=>!botReplyPresentation(l).recordReady));
 const ended=botLanes({room:true,busy:false,bots:[a,b],items});
 assert.ok(ended.filter(l=>!l.human).every(l=>botReplyPresentation(l).recordReady));
 const next=botLanes({room:true,busy:true,bots:[a,b],items:[...items,{id:'next-user',kind:'user',text:'Next'}]});
 assert.equal(botReplyPresentation(next[1]).recordReady,true,'A new turn must not hide completed history');
});

test('native room cancellation is a neutral status, while identical member/user prose is untouched',()=>{
 const raw='member turn cancelled',items=[
  {id:'user',human:true,kind:'message',text:raw},
  {id:'member',kind:'message',botID:'a',nativeEventKind:'message.member',text:raw},
  {id:'cancelled',kind:'notice',nativeEventKind:'turn.cancelled',taskID:'old-task',memberID:'a',executionGeneration:1,text:raw,retryable:true},
  {id:'ordinary-notice',kind:'notice',text:raw}];
 const original=JSON.stringify(items),projected=botRoomItems(items),lanes=botLanes({room:true,bots:[a,b],items:projected});
 assert.equal(JSON.stringify(items),original,'The native event log was rewritten');
 assert.deepEqual(projected.slice(0,2).map(i=>[i.kind,i.text]),[['user',raw],['assistant',raw]]);
 assert.equal(lanes[1].items[0].text,raw);assert.equal(lanes[1].actor.id,'a');
 assert.deepEqual(botRoomNoticePresentation(projected[2]),{state:'cancelled',label:'已取消',detail:'',retry:null});
 assert.equal(botRoomNoticePresentation(projected[1]),null);
 assert.equal(botRoomNoticePresentation(projected[3]),null,'Unknown notices cannot be classified by wording');
});

test('a stale cancellation cannot stop a newer generation or hide its actual response',()=>{
 const cancelled={id:'old-cancel',kind:'notice',nativeEventKind:'turn.cancelled',taskID:'task',memberID:'a',executionGeneration:1,text:'member turn cancelled'};
 const current={id:'new-answer',kind:'assistant',botID:'b',executionGeneration:2,text:'真正的新回复'};
 const snapshot={room:true,busy:true,bots:[a,b],workMemberID:'b',items:[user,cancelled,{...user,id:'new-user'},current]};
 const lanes=botLanes(snapshot),live=lanes.at(-1);
 assert.equal(live.active,true);assert.equal(live.actor.id,'b');assert.equal(botPhase(snapshot,live),'collaborating');
 assert.equal(botReplyPresentation(lanes.at(-2)).visible[0],current);assert.equal(botReplyPresentation(live).hasFailures,false);
 assert.equal(lanes.find(l=>l.items.includes(cancelled)).system,true);
});

test('real room failure keeps details and only retries a native eligible complete attempt tuple',()=>{
 const failed={id:'failure-event',kind:'notice',nativeEventKind:'turn.failed',taskID:'task-a',memberID:'a',executionGeneration:4,text:'Actual provider failure',retryable:false};
 assert.deepEqual(botRoomNoticePresentation(failed),{state:'failed',label:'失败',detail:'Actual provider failure',retry:null});
 const deferred={...failed,nativeEventKind:'turn.deferred',retryable:true};
 assert.deepEqual(botRoomNoticePresentation(deferred),{state:'deferred',label:'等待重试',detail:failed.text,retry:{eventID:failed.id,memberID:'a',taskID:'task-a',executionGeneration:4}});
 for(const change of [{id:''},{taskID:''},{memberID:'',botID:''},{executionGeneration:0},{executionGeneration:4.1},{executionGeneration:true},{executionGeneration:'4'}]){
  assert.equal(botRoomNoticePresentation({...deferred,...change}).retry,null,'Malformed/stale attempt acquired a retry control');
 }
 const historical=botRoomNoticePresentation({...deferred,retryable:false});
 assert.equal(historical.retry,null,'A retired attempt cannot retain its retry button');
 assert.equal(historical.label,'已暂缓','History must not imply that another retry is pending');
});
