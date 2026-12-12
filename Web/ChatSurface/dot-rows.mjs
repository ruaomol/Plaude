import captions from '../../Resources/Reference/Duet/work-captions.json' with {type:'json'};
import {voiceTurnSegments} from './model.mjs';

// Pi supplies full, stable block identities. A wait occupies the gap after
// the last visible row, from the first typing sign through its final step.
export function dotRows(segments,active,phase) {
  const rows=[];
  let anchor='';
  const working=active&&!['stopping','question','approval'].includes(phase);
  for (const segment of voiceTurnSegments(segments)) {
    if(segment.kind==='activity'){
      const items=segment.items.filter(item=>item.kind==='tool'||item.text?.trim());
      // Empty assistant deltas and hidden control events can separate two
      // native activity segments without creating a new visible anchor.
      if(rows.at(-1)?.kind==='work')rows.at(-1).items.push(...items);
      else if(items.length)rows.push({kind:'work',key:'work/'+anchor,items});
      continue;
    }
    for (const item of segment.items) {
      if(segment.kind==='response'&&item.kind!=='notice'&&(item.kind!=='assistant'||!item.text?.trim()))continue;
      const kind=segment.kind==='response'?item.kind:segment.kind;
      rows.push({kind,key:'row/'+item.id,item});
      anchor=item.id;
    }
  }
  const tail=rows.findLast(row=>row.item?.widget?.type!=='background_tasks');
  if(!tail&&working)rows.unshift({kind:'work',key:'work/',items:[],live:true});
  if(tail&&working)tail.live=true;
  for (let i=0;i<rows.length;i++) {
    const row=rows[i];
    if(row.kind==='work'){
      // After plain answers keep the disclosure accessible without a separate
      // permanent "Thought process" line. A failed or completed tool stays visible.
      row.quiet=i===0&&rows[1]?.kind==='assistant'&&row.items.every(item=>item.kind==='thought');
    }else if(row.kind==='assistant'){
      row.above=rows[i-1]?.kind==='assistant';
      row.below=rows[i+1]?.kind==='assistant';
    }
  }
  return rows;
}

export function dotWorkCaption(items,locale) {
  const pending=items.findLast(item=>item.pending&&item.kind==='tool');
  let name='thinking';
  if(pending){
    switch(pending.toolName){
      case 'web_search':case 'search_files':name='searching';break;
      case 'read_file':case 'list_directory':case 'web_fetch':case 'web_extract':case 'fetch_url':
      case 'browser_get_page':case 'skill_read':case 'skill_view':case 'read_skill':name='reading';break;
      case 'write_file':case 'patch':name='writing';break;
      case 'delegate_task':case 'start_background_task':name='starting_task';break;
      default:name='working';
    }
  }
  return (captions[locale]||captions['en-US'])['aibo_work_caption_'+name];
}
