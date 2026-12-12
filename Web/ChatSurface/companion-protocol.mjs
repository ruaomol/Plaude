import {classifyTool,deriveSummary,reasoningSummary,tokenUsageTotal,formatTokenCount} from '../../Resources/Companion/OrbCordis/Source/transcript-model.js';

// The upstream models stay unchanged. Only Pi tool names and native usage
// buckets are translated at this boundary; display never owns execution.
const names={read_file:'read',search_files:'grep',write_file:'write',patch:'edit',terminal:'bash',execute_code:'run_code',web_extract:'web_fetch'};
export function companionTool(item){
  const name=names[item.toolName]||item.toolName||'',variant=classifyTool(name);
  return {...item,summary:deriveSummary(variant,item.request||'{}'),variant};
}
export function companionThought(item){return reasoningSummary(item.text,item.pending===true);}
export function companionUsage(usage){const total=tokenUsageTotal(usage);return total===null?'':formatTokenCount(total);}
export function appendTranslationRows(items,translations){
  return [...items,...translations.flatMap(t=>[
    {id:t.id+':source',kind:'user',text:t.source,images:t.images||[],ephemeral:true},
    {id:t.id+':translation',kind:'assistant',text:t.text,ephemeral:true,pending:t.running,error:t.error}
  ])];
}

// Samples are native completed-turn receipts. A turn can contain several text,
// thought and tool blocks; its usage belongs to its final assistant block.
// When old history lacks matching receipts, leave it unknown rather than
// repeating the latest turn's count against every message.
export function assignReplyUsage(items,samples){
  const groups=[];let reply=null,pending=false;
  for(const item of items){if(item.kind==='user'){if(reply&&!pending)groups.push(reply);reply=null;pending=false;}else {pending ||= item.pending===true;if(item.kind==='assistant'&&item.text)reply=item.id;}}
  if(reply&&!pending)groups.push(reply);
  if(groups.length!==samples.length)return items;
  const byID=new Map(groups.map((id,i)=>[id,samples[i]]));
  return items.map(item=>byID.has(item.id)?{...item,usage:byID.get(item.id)}:item);
}
