// Presentation groups over original native message/tool IDs. No synthetic
// messages, timers for text, task queue or model-side conversation state.
import {operationalMessageOrigin} from './operational-message.mjs';

export function botRoomItems(items=[]) {
 return items.map(item=>({...item,kind:item.kind==='notice'?'notice':item.human||operationalMessageOrigin(item)?'user':'assistant'}));
}

const startsTurn=lane=>lane?.human||lane?.operationalOrigin;

function roomActivity(snapshot,lanes) {
 if(!snapshot.busy&&!snapshot.botWorking&&!snapshot.waitingApproval&&!snapshot.stopping)return;
 const phase=snapshot.stopping||snapshot.workState==='stopping'?'stopping'
  :snapshot.waitingApproval||snapshot.workState==='approval'?'approval'
  :snapshot.workState==='queued'?'queued'
  :snapshot.workState==='running'?'running':'collaborating';
 const actor=snapshot.bots?.find(bot=>bot.id===snapshot.workMemberID);
 const start=lanes.findLastIndex(startsTurn);
 for(const lane of lanes.slice(start+1))if(!lane.human&&!lane.system)lane.turnActive=true;
 // Hosted rooms publish complete assistant events. A new execution, even
 // for the same member, must never make their previous message stream again.
 lanes.push({id:'room-working',work:true,active:true,phase,taskID:snapshot.workTaskID,items:[],actor,participants:actor?[actor]:[]});
}

// Native terminal events are statuses, never member prose. Keep the original
// event/task/generation identity; wording in genuine messages has no bearing.
export function botRoomNoticePresentation(item) {
 if(item?.kind!=='notice')return null;
 if(item.nativeEventKind==='turn.cancelled')return {state:'cancelled',label:'已取消',detail:'',retry:null};
 if(!['turn.failed','turn.deferred'].includes(item.nativeEventKind))return null;
 const generation=item.executionGeneration,memberID=item.memberID||item.botID;
 const retry=item.retryable===true&&typeof item.id==='string'&&item.id&&typeof item.taskID==='string'&&item.taskID&&
  typeof memberID==='string'&&memberID&&Number.isSafeInteger(generation)&&generation>0
  ?{eventID:item.id,memberID,taskID:item.taskID,executionGeneration:generation}:null;
 const deferred=item.nativeEventKind==='turn.deferred';
 return {state:deferred?'deferred':'failed',label:deferred?(retry?'等待重试':'已暂缓'):retry?'这次回复未能完成，可以重试。':'失败',detail:item.text||'',retry};
}

export function botLanes(snapshot) {
 const items=snapshot.items||[],room=!!snapshot.room,lanes=[];
 let reply;
 const owner=snapshot.owner||snapshot.botParticipants?.[0]||snapshot.bots?.find(b=>b.sessionID===snapshot.sessionID);
 for(const item of items){
  if(item.kind==='callRecord'){
   lanes.push({id:item.id,call:true,system:true,record:item.callRecord,items:[]});reply=null;continue;
  }
  const operationalOrigin=operationalMessageOrigin(item);
  if(operationalOrigin){
   lanes.push({id:'event:'+item.id,system:true,operationalOrigin,items:[item]});reply=null;continue;
  }
  if(item.kind==='user'||item.human){
   lanes.push({id:'user:'+item.id,human:true,items:[item]});reply=null;continue;
  }
  if(item.kind==='control')continue;
  if(room&&item.kind==='notice'){lanes.push({id:'event:'+item.id,system:true,items:[item]});reply=null;continue;}
  const actor=room?(snapshot.bots||[]).find(b=>b.id===item.botID)||{id:item.botID,name:item.name,avatarShape:item.avatarShape,avatarColor:item.avatarColor}:owner;
  const previous=lanes.at(-1);
  const previousItem=reply?.items.at(-1);
  const differentRoomTurn=room&&(reply?.actor?.id!==actor?.id
   ||(previousItem?.taskID||item.taskID)&&(previousItem?.taskID!==item.taskID||previousItem?.executionGeneration!==item.executionGeneration));
  if(!reply||differentRoomTurn){
   const turnID=item.projectionTurnID||(startsTurn(previous)?previous.items[0].id:item.id);
   const key=room?'reply:'+item.id:'reply:'+turnID;
   reply={id:lanes.some(lane=>lane.id===key)?key+':'+item.id:key,turnID:room?undefined:turnID,items:[],actor};lanes.push(reply);
  }
  reply.items.push(item);
 }
 if(room){roomActivity(snapshot,lanes);return lanes;}
 const live=!!snapshot.busy||!!snapshot.botWorking;
 if(live){
  const participants=snapshot.botParticipants||[],last=lanes.at(-1);
  if(!last||last.human||last.system){
   reply={id:'reply:'+(last?.items[0]?.id||'pending'),items:[],actor:participants[0]||owner};lanes.push(reply);
  }else reply=last;
  reply.active=true;reply.participants=participants.length?participants:reply.actor?[reply.actor]:[];
  // Call records can split one turn across lanes; those lanes share completion.
  const start=lanes.findLastIndex(startsTurn);
  for(const lane of lanes.slice(start+1))if(!lane.human&&!lane.system)lane.turnActive=true;
 }
 return lanes;
}
export function botPhase(snapshot,lane) {
 if(!lane?.active)return'idle';
 if(lane.work)return lane.phase;
 if(snapshot.cancelling)return'stopping';
 if(snapshot.awaitingApproval||snapshot.waitingApproval)return'approval';
 if(snapshot.questions?.length)return'question';
 if(lane.items.some(item=>item.kind==='tool'&&item.pending&&item.widget?.action==='create'))return'spawning';
 if(lane.items.some(item=>item.kind==='tool'&&item.pending))return'tool';
 if(snapshot.botWorking&&!snapshot.busy)return'collaborating';
 if(lane.items.at(-1)?.kind==='assistant'&&lane.items.at(-1)?.text)return'writing';
 return'thinking';
}

// Match PiKit.ConversationTurn.answer: prose before a later thought/tool
// belongs to the work record. Never guess from wording or withhold live text.
// Actual result widgets and notices remain part of the conversation.
const resultWidgets=new Set(['background_tasks','skills','tasks','image_generation']);
const colleagueActions=new Set(['create','group','message','delete','clear']);
export function botReplyPresentation(lane,seenReceipts=new Set()) {
 const items=lane.items||[],boundary=items.findLastIndex(item=>item.kind==='thought'||item.kind==='tool');
 const rich=item=>item.kind==='assistant'&&(item.attachments?.length||Object.keys(item.intelligentPrograms||{}).length);
 const dialogue=new Set(),inline=new Set();
 for(const item of items){
  const widget=item.widget;
  if(item.kind!=='tool'||widget?.type!=='bot_collaboration'||!colleagueActions.has(widget.action))continue;
  const live=item.pending&&(lane.active||lane.turnActive);
  const verifiedExchange=widget.privateMessage===true&&widget.exchangeAvailable===true;
  if(!verifiedExchange&&(widget.failed||widget.ambiguous||(!live&&widget.acknowledged!==true)))continue;
  if(widget.receiptID&&seenReceipts.has(widget.receiptID))continue;
  if(widget.receiptID)seenReceipts.add(widget.receiptID);
  inline.add(item.id);
 }
 const handoff=item=>inline.has(item.id)&&['message','group'].includes(item.widget.action);
 // A genuine handoff keeps its colleague-facing introduction and response,
 // even when low-level discovery or memory tools sit between those messages.
 items.forEach((item,index)=>{if(!handoff(item))return;for(const direction of [-1,1])for(let i=index+direction;i>=0&&i<items.length;i+=direction){const peer=items[i];if(handoff(peer)||peer.kind==='notice')break;if(peer.kind==='assistant'){dialogue.add(peer.id);break;}}});
 const visible=items.filter((item,index)=>item.kind==='notice'||rich(item)||dialogue.has(item.id)||inline.has(item.id)||item.kind==='tool'&&resultWidgets.has(item.widget?.type)||index>boundary);
 const records=items.filter((item,index)=>index<=boundary&&item.kind!=='notice'&&!rich(item)&&!dialogue.has(item.id)&&item.widget?.type!=='image_generation');
 return {visible,records,recordReady:!lane.active&&!lane.turnActive&&records.length>0,answer:items.slice(boundary+1),hasFailures:records.some(item=>item.kind==='tool'&&(item.widget?.type==='bot_collaboration'?item.widget.failed:item.status==='failed')),signature:visible.map(item=>item.id).join('|')};
}
