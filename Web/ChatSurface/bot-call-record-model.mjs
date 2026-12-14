// A call is a native-owned record, not a fabricated user/assistant turn. The
// adapter only groups its real IDs for display; it never rewrites history.
import {groupTurns} from './model.mjs';
import {operationalMessageOrigin} from './operational-message.mjs';

const ids=value=>Array.isArray(value)?value.filter(id=>typeof id==='string'&&id.length>0):[];
const rich=item=>item.attachments?.length||Object.keys(item.intelligentPrograms||{}).length;
const stamp=value=>typeof value==='number'&&Number.isFinite(value)&&value>0?value:typeof value==='string'?Date.parse(value):NaN;

function callPosition(record,items,index){
 const admitted=ids(record.itemIDs).map(id=>index.get(id)).filter(Number.isFinite);
 if(index.has(record.anchorItemID))return index.get(record.anchorItemID);
 if(admitted.length)return Math.min(...admitted);
 if(index.has(record.anchorBeforeItemID))return index.get(record.anchorBeforeItemID);
 if(index.has(record.anchorAfterItemID))return index.get(record.anchorAfterItemID)+1;
 if(record.anchorAtStart===true)return 0;
 // Old foreground archives predate canonical anchors. Their real admission
 // time may position a receipt, but never classifies/suppresses speech.
 const start=stamp(record.startedAt);
 if(Number.isFinite(start)){
  const after=items.findIndex(item=>stamp(item.timestamp)>=start);
  if(after>=0)return after;
  if(items.some(item=>Number.isFinite(stamp(item.timestamp))))return items.length;
 }
 // An unanchored receipt must not chase each newly appended message forever.
 return 0;
}

export function botCallTranscript(record){
 const seen=new Set();
 return (record?.transcript||[]).filter(entry=>{
  if(!entry||typeof entry.id!=='string'||seen.has(entry.id)||!['user','assistant'].includes(entry.role)||typeof entry.text!=='string'||!entry.text.trim())return false;
  seen.add(entry.id);return true;
 });
}

export function botCallDuration(record){
 if(Number.isFinite(record?.duration)&&record.duration>=0)return record.duration;
 const {startedAt,endedAt}=record||{};
 return Number.isFinite(startedAt)&&Number.isFinite(endedAt)&&endedAt>=startedAt?(endedAt-startedAt)/1000:0;
}
export function botCallTime(record){
 const total=Math.floor(botCallDuration(record));
 return Math.floor(total/60)+':'+String(total%60).padStart(2,'0');
}

export function botCallProjection(snapshot){
 const items=snapshot.items||[],seen=new Set(),records=(snapshot.callRecords||[]).filter(record=>{
  if(!record||typeof record.id!=='string'||!record.id||typeof record.lifetime!=='string'||!record.lifetime||seen.has(record.id))return false;
  seen.add(record.id);return true;
 });
 if(!records.length)return snapshot;
 const hidden=new Set(ids(snapshot.suppressedItemIDs));
 const index=new Map(items.map((item,position)=>[item.id,position])),markers=new Map();
 for(const record of records){
  const position=callPosition(record,items,index);
  if(!markers.has(position))markers.set(position,[]);
  markers.get(position).push({id:'call-record:'+record.id,kind:'callRecord',callRecord:record});
 }
 const projected=[];let turnID,splitTurn=false;
 for(let position=0;position<=items.length;position++){
  if(markers.has(position))splitTurn=true;
  projected.push(...markers.get(position)||[]);
  const item=items[position];if(!item)continue;
  if(item.kind==='user'||item.human){turnID=item.id;splitTurn=false;}
  // Real tool/approval cards and rich results are fail-open even if an
  // incorrect broad hide list reaches the renderer. No wording classification.
  if(!hidden.has(item.id)||item.kind==='tool'||item.kind==='notice'||rich(item)||operationalMessageOrigin(item)){
   // If a conversational user item is hidden but its true native tool/result
   // remains, keep the original turn owner for file cards and copy RPCs.
   projected.push(!snapshot.room&&turnID&&(splitTurn||hidden.has(turnID))&&item.id!==turnID?{...item,projectionTurnID:turnID}:item);
  }
 }
 return {...snapshot,items:projected};
}

// Keep work grouped by its native user ID even if a receipt falls between a
// tool and its result, or the initiating utterance is hidden from the thread.
export function workspaceCallTurns(snapshot){
 const groups=groupTurns(snapshot.items||[]),latest=groups.at(-1)?.id;
 if(!snapshot.callRecords?.length)return {groups,latest};
 const owners=new Map();
 for(const group of groups){
  if(group.user)owners.set(group.user.id,group);
  for(const item of group.items)owners.set(item.id,group);
 }
 const rows=[],visible=new Map();
 for(const item of botCallProjection(snapshot).items){
  if(item.kind==='callRecord'){
   if(Number.isFinite(item.callRecord.endedAt)||(snapshot.dotColor&&item.callRecord.source==='duet'))rows.push({id:item.id,user:null,items:[],callRecord:item.callRecord});
   continue;
  }
  const owner=owners.get(item.id);
  if(!owner)continue;
  if(!visible.has(owner.id)){
   const row={id:owner.id,user:null,items:[]};
   visible.set(owner.id,row);
   rows.push(row);
  }
  const row=visible.get(owner.id);
  if(owner.user?.id===item.id)row.user=owner.user;
  else row.items.push(item);
 }
 return {groups:rows,latest};
}
