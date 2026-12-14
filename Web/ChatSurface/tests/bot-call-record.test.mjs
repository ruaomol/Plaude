import test from 'node:test';
import assert from 'node:assert/strict';
import {workspaceCallTurns,botCallProjection,botCallTime,botCallTranscript} from '../bot-call-record-model.mjs';
import {botLanes} from '../bot-thread-model.mjs';

const record={id:'native-call-1',lifetime:'lifetime-1',startedAt:1000,endedAt:53000,duration:52,anchorItemID:'voice-user',itemIDs:['voice-user','voice-answer'],turnIDs:['voice-user'],workTurnIDs:[],transcript:[{id:'voice-user',role:'user',text:'你好'},{id:'voice-answer',role:'assistant',speakerID:'bot',speakerName:'同事',text:'你好。'}]};

test('one native call marker replaces only the explicitly suppressed speech items at their original position',()=>{
 const items=[{id:'before-user',kind:'user',text:'Earlier work'},{id:'before-answer',kind:'assistant',text:'Ready'},
  {id:'voice-user',kind:'user',text:'你好'},{id:'voice-answer',kind:'assistant',text:'你好。'},
  {id:'later-user',kind:'user',text:'Next task'},{id:'later-answer',kind:'assistant',text:'Next result'}];
 const snapshot={items,callRecords:[record],suppressedItemIDs:['voice-user','voice-answer']},saved=JSON.stringify(snapshot);
 const projection=botCallProjection(snapshot);
 assert.deepEqual(projection.items.map(i=>i.id),['before-user','before-answer','call-record:native-call-1','later-user','later-answer']);
 const lanes=botLanes(projection);
 assert.deepEqual(lanes.map(l=>l.id),['user:before-user','reply:before-user','call-record:native-call-1','user:later-user','reply:later-user']);
 assert.equal(lanes[2].call,true);assert.equal(lanes[2].record,record);
 assert.equal(JSON.stringify(snapshot),saved,'Presentation cannot delete native history or edit call transcripts');
});

test('work turns, tools, notices and rich outputs retain their native identity and file owner',()=>{
 const items=[{id:'voice-user',kind:'user',text:'Not a keyword classifier'},
  {id:'tool',kind:'tool',status:'failed',question:true},
  {id:'file-result',kind:'assistant',text:'Call me later',attachments:[{id:'actual-output'}]},
  {id:'interactive',kind:'assistant',intelligentPrograms:{0:{programID:'native-ui'}}},
  {id:'notice',kind:'notice',text:'Native permission failed'},
  {id:'voice-answer',kind:'assistant',text:'Thanks'}];
 const projection=botCallProjection({items,callRecords:[record],suppressedItemIDs:items.map(i=>i.id)});
 assert.deepEqual(projection.items.map(i=>i.id),['call-record:native-call-1','tool','file-result','interactive','notice']);
 const reply=botLanes(projection).find(l=>!l.system);
 assert.equal(reply.turnID,'voice-user');assert.equal(reply.id,'reply:voice-user');
 assert.equal(reply.items[0].projectionTurnID,'voice-user','A hidden speech item cannot orphan real output files or copy RPCs');
 const work=botCallProjection({items,callRecords:[{...record,workTurnIDs:['voice-user']}],suppressedItemIDs:['voice-user','voice-answer']});
 assert.ok(!work.items.some(item=>item.id==='voice-user'),'Spoken task request stays in its call record');
 assert.equal(botLanes(work).find(l=>!l.system).turnID,'voice-user','Actual work retains the original user owner');
});

test('no record or missing hide list leaves normal conversation text visible regardless wording',()=>{
 const snapshot={items:[{id:'work',kind:'assistant',text:'语音通话已结束，我在处理文件。'}],suppressedItemIDs:['work']};
 assert.equal(botCallProjection(snapshot),snapshot);
 const noHide=botCallProjection({...snapshot,suppressedItemIDs:[],callRecords:[record]});
 assert.ok(noHide.items.some(i=>i.id==='work'));
});

test('a native call receipt cannot absorb an operational work dispatch',()=>{
 const dispatched={id:'voice-user',kind:'user',botOperationalOrigin:'voice_work',text:'Forwarded task'};
 const reply={id:'result',kind:'assistant',text:'Ready'};
 const lanes=botLanes(botCallProjection({items:[dispatched,reply],suppressedItemIDs:[dispatched.id],callRecords:[record]}));
 assert.equal(lanes[0].call,true);
 assert.equal(lanes[1].operationalOrigin,'voice_work');
 assert.equal(lanes[1].items[0],dispatched);
 assert.equal(lanes[2].turnID,dispatched.id);
});

test('records remain unique, use exact anchors and preserve native order for consecutive calls',()=>{
 const items=[{id:'earlier',kind:'assistant',text:'Earlier'},{id:'later',kind:'user',text:'Later'}];
 const second={...record,id:'call-2',lifetime:'lifetime-2',anchorItemID:undefined,anchorAfterItemID:'earlier',itemIDs:[]};
 const third={...second,id:'call-3',lifetime:'lifetime-3'};
 const projection=botCallProjection({items,callRecords:[second,second,third,{id:'invalid'}]});
 assert.deepEqual(projection.items.map(i=>i.id),['earlier','call-record:call-2','call-record:call-3','later']);
});

test('call transcripts use stable native speaker entries and duration without client clocks',()=>{
 assert.equal(botCallTime(record),'0:52');
 assert.equal(botCallTime({startedAt:1000,endedAt:3662000}),'61:01');
 assert.equal(botCallTime({duration:NaN}),'0:00');
 assert.deepEqual(botCallTranscript({...record,transcript:[...record.transcript,record.transcript[0],{id:'tool',role:'tool',text:'Internal action'}]}),record.transcript);
});

test('foreground call receipts stay at their canonical admission boundary after new typed turns and reload',()=>{
 const foreground={...record,anchorItemID:'other-session-user',itemIDs:[],anchorAfterItemID:'earlier'};
 const items=[{id:'earlier',kind:'assistant'},{id:'typed-after',kind:'user'},{id:'answer-after',kind:'assistant'}];
 for(const count of [1,2,3])assert.deepEqual(botCallProjection({items:items.slice(0,count),callRecords:[foreground]}).items.map(i=>i.id),['earlier','call-record:native-call-1',...items.slice(1,count).map(i=>i.id)]);
 const empty={...foreground,anchorAfterItemID:undefined,anchorAtStart:true};
 assert.equal(botCallProjection({items,callRecords:[empty]}).items[0].kind,'callRecord');
 const legacy={...foreground,anchorAfterItemID:undefined,startedAt:2000};
 const replay=[{id:'replayed-older',timestamp:1000},{id:'replayed-newer',timestamp:3000}];
 assert.deepEqual(botCallProjection({items:replay,callRecords:[legacy]}).items.map(i=>i.id),['replayed-older','call-record:native-call-1','replayed-newer']);
 assert.equal(botCallProjection({items,callRecords:[legacy]}).items[0].kind,'callRecord','Undated legacy records cannot chase every appended message');
 assert.equal(botCallProjection({items:items.map(i=>({...i,timestamp:0})),callRecords:[legacy]}).items[0].kind,'callRecord','Missing room timestamps are not real epoch timestamps');
});
test('a pinned foreground receipt cannot orphan a late canonical work result from its original user owner',()=>{
 const foreground={...record,anchorItemID:'different-session',itemIDs:[],anchorAfterItemID:'progress'};
 const items=[{id:'real-user',kind:'user'},{id:'progress',kind:'assistant',text:'Working'},
  {id:'late-tool',kind:'tool'},{id:'late-answer',kind:'assistant',text:'Actual result'}];
 const lanes=botLanes(botCallProjection({items,callRecords:[foreground]})),reply=lanes.at(-1);
 assert.equal(reply.turnID,'real-user');
 assert.equal(new Set(lanes.map(l=>l.id)).size,lanes.length,'A receipt splits presentation lanes, not native turn ownership');
 assert.deepEqual(reply.items.map(i=>i.id),['late-tool','late-answer']);
});

test('workspace receipts leave typed turns and work owners intact across live and ended snapshots',()=>{
 const items=[{id:'typed',kind:'user'}, {id:'voice-user',kind:'user'}, {id:'voice-answer',kind:'assistant'}];
 const snapshot={items,callRecords:[{...record,endedAt:null}],suppressedItemIDs:record.itemIDs};
 const live=workspaceCallTurns(snapshot);
 assert.deepEqual(live.groups.map(g=>g.id),['typed']);
 assert.equal(live.latest,'voice-user');
 const ended=workspaceCallTurns({...snapshot,callRecords:[record]});
 assert.deepEqual(ended.groups.map(g=>g.id),['typed','call-record:native-call-1']);
 assert.equal(ended.groups[1].callRecord,record);
 const work=workspaceCallTurns({...snapshot,items:[...items,{id:'run',kind:'tool'},{id:'result',kind:'assistant'}],callRecords:[record]});
 assert.equal(work.groups.at(-1).user,null);
 assert.equal(work.groups.at(-1).id,'voice-user');
 assert.deepEqual(work.groups.at(-1).items.map(i=>i.id),['run','result']);
});

test('Cuet archives and live Duet calls stay independent of native reply ownership',()=>{
 const cuet={id:'cuet-1',lifetime:'cuet-1',source:'cuet',anchorAtStart:true,startedAt:400,endedAt:420,
   transcript:[{id:'c1',role:'user',text:'quote'},{id:'c2',role:'assistant',text:'answer'}]};
 const items=[{id:'voice-user',kind:'user',text:'hello'},{id:'voice-answer',kind:'assistant',text:'ok'},
   {id:'typed',kind:'user',text:'hello'},{id:'typed-answer',kind:'assistant',text:'ok'}];
 for(const endedAt of [null,53000]){
  const calls=[cuet,{...record,source:'duet',endedAt}];
  const {groups,latest}=workspaceCallTurns({items,dotColor:"orange",callRecords:calls,suppressedItemIDs:record.itemIDs});
  assert.deepEqual(groups.map(g=>g.id),['call-record:cuet-1','call-record:native-call-1','typed']);
  assert.deepEqual(groups.slice(0,2).map(g=>g.callRecord),calls);
  assert.equal(latest,'typed');
  assert.equal(groups.at(-1).items[0].id,'typed-answer');
  assert.equal(botCallTranscript(groups[0].callRecord).length,2);
 }
 assert.equal(workspaceCallTurns({items:[],callRecords:[cuet]}).groups.length,1);
});

test('Duet history never crosses typed messages or task actions',()=>{
 const first={...record,id:'first',lifetime:'first',source:'cuet',anchorItemID:'',itemIDs:[],anchorAtStart:true};
 const last={...record,id:'last',lifetime:'last',source:'duet',anchorItemID:'',itemIDs:[],anchorAfterItemID:'boundary'};
 for(const kind of ['user','tool','notice']){
  const {groups}=workspaceCallTurns({dotColor:'orange',items:[{id:'boundary',kind,text:'keep'}],callRecords:[first,last]});
  assert.deepEqual(groups.map(g=>g.callRecord?.id??'visible'),['first','visible','last']);
 }
});

test('ordinary Chat and Code never display a live Duet receipt',()=>{
 for(const mode of ['chat','code']){
  const snapshot={mode,dotColor:'',items:[],callRecords:[{...record,source:'duet',endedAt:null}]};
  assert.equal(workspaceCallTurns(snapshot).groups.length,0);
 }
});
