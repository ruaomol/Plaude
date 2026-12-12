// The adapter owns presentation only. ACP IDs and question replies remain native.
export function groupTurns(items) {
  const turns = [];
  for (const item of items) {
    if (item.kind === 'user') turns.push({id:item.id,user:item,items:[]});
    else if(item.kind==='notice'&&item.eventKind)turns.push({id:item.id,user:null,items:[item]});
    else {
      if (!turns.length) turns.push({id:item.id,user:null,items:[]});
      turns.at(-1).items.push(item);
    }
  }
  return turns;
}
export function splitToolExchange(value='') {
  const lines=String(value).replaceAll('\r\n','\n').replaceAll('\r','\n').split('\n');
  const first=lines.findIndex(line=>line.trim());
  const request=first>=0&&lines[first].trim().toLowerCase()==='request'?first:-1;
  const response=request<0?-1:lines.findIndex((line,index)=>index>request&&line.trim().toLowerCase()==='response');
  if(request<0||response<0)return {hasExchange:false,request:'',response:String(value)};
  return {hasExchange:true,request:lines.slice(request+1,response).join('\n').trim(),response:lines.slice(response+1).join('\n').trim()};
}
export function terminalOutputText(value='') {
  let lines=String(value).replaceAll('\r\n','\n').replaceAll('\r','\n').split('\n');
  while(lines.length&&!lines[0].trim())lines.shift();
  const exchange=splitToolExchange(lines.join('\n'));
  if(exchange.hasExchange)lines=exchange.response.split('\n');
  const nativeSummary=lines[0]?.trim().replace(/^#{1,6}\s*/, '').toLowerCase()==='terminal result';
  if(nativeSummary){
    lines.shift();while(lines.length&&!lines[0].trim())lines.shift();
  }
  if((nativeSummary||exchange.hasExchange)&&lines[0]?.trim().startsWith('```')&&lines.at(-1)?.trim()==='```'){lines.shift();lines.pop();}
  if(nativeSummary)lines=lines.map(line=>line.replace(/^\s*[-*]\s+\*\*([^*]+):\*\*\s*/, '$1: '));
  while(lines.length&&!lines.at(-1))lines.pop();
  return lines.join('\n');
}
// A fenced block has to use a fence longer than any backtick run in the body,
// otherwise the original Markdown parser closes it early.
function fenceFor(text){const longest=Math.max(0,...(String(text).match(/`+/g)||[]).map(run=>run.length));return '`'.repeat(Math.max(3,longest+1));}
export function fencedCode(text='',language=''){const body=String(text).replace(/\n+$/,'');return fenceFor(body)+(language||'')+'\n'+body+'\n'+fenceFor(body);}
function structuredJSON(value){
  const text=String(value??'').trim();
  if(!text.startsWith('{')&&!text.startsWith('['))return null;
  try{JSON.parse(text);return text;}catch{return null;}
}
// Tool details follow the desktop renderer: a titled code block per section
// (Request/Response, or Code/Result for execute_code) instead of a bespoke card.
export function toolDetailSections(item={},kind='tool'){
  const detail=String(item.detail||''),exchange=splitToolExchange(detail),request=item.request||exchange.request||'';
  const sections=[];
  if(kind==='code'){
    const code=structuredJSON(item.command)??String(item.command||request||'').trim();
    if(code)sections.push({id:'code',title:'Code',language:/^\s*[{[]/.test(code)?'json':'python',text:code});
  }else if(String(request).trim()){
    const pretty=structuredJSON(request)??String(request).trim();
    sections.push({id:'request',title:'Request',language:/^\s*[{[]/.test(pretty)?'json':'',text:pretty});
  }
  const response=kind==='bash'||kind==='code'?terminalOutputText(detail):exchange.hasExchange?exchange.response:detail;
  if(response){
    const pretty=structuredJSON(response);
    const error=item.status==='failed';
    sections.push({id:'response',title:error?'Error':kind==='code'?'Result':'Response',language:error?'':pretty?'json':item.mobileDiff?'diff':'',text:pretty||response,...error?{error:true}:{}});
  }
  return sections;
}
export function projectTurn(turn) {
  const lastActivity = turn.items.findLastIndex(x => x.kind === 'tool' || x.kind === 'thought');
  const activity=lastActivity < 0 ? [] : turn.items.slice(0,lastActivity+1),chapters=[];
  for(const item of activity) {
    if(item.question) chapters.push({id:item.id,kind:'question',items:[item]});
    else if(chapters.at(-1)?.kind==='activity')chapters.at(-1).items.push(item);
    else chapters.push({id:item.id,kind:'activity',items:[item]});
  }
  return {
    ...turn,
    segments:conversationSegments(turn.items),
    activity,chapters,widgets:turn.items.filter(x=>x.widget),
    response:turn.items.slice(lastActivity+1),
    questions:turn.items.filter(x=>x.question),
    tools:turn.items.filter(x=>x.kind==='tool'&&!x.question)
  };
}
// A timeline belongs to one contiguous activity segment. Completed timeline
// components latch their settled state; appending future tools to that same
// component reopens an old group and moves already rendered prose into it.
export function conversationSegments(items) {
  const segments=[];
  for(const item of items){
    const kind=item.question?'question':item.widget?'widget':item.kind==='tool'||item.kind==='thought'?'activity':'response';
    if((kind==='activity'||kind==='response')&&segments.at(-1)?.kind===kind)segments.at(-1).items.push(item);
    else segments.push({id:item.id,kind,items:[item]});
  }
  return segments;
}
// ACP tools retain their own identities. Only semantic categories and observed
// paths are adapted for the original IH caption formatter; no steps are invented.
export function activitySummaryData(items,active=false) {
  const tools=items.filter(x=>x.kind==='tool'&&!x.question&&!x.widget),settled=tools.filter(x=>!x.pending);
  const selected=active&&settled.length?settled:tools,groups=new Map();
  for(const item of selected){
    const category=item.skill&&item.toolName!=='skills_list'?'skill':item.toolName==='memory'?(item.memoryAction==='view'||item.memoryAction==='read'?'auto_memory_read':item.memoryAction==='add'?'auto_memory_create':'auto_memory_edit'):({read_file:'read',write_file:'write',patch:'edit',search_files:'grep',web_search:'web',web_extract:'web_fetch',web_fetch:'web_fetch',fetch_url:'web_fetch',browser_navigate:'web_fetch',browser_open:'web_fetch',browser_get_page:'web_fetch',terminal:'bash',process:'bash',execute_code:'code',delegate_task:'task',todo:'todo'})[item.toolName]||'unknown';
    if(!groups.has(category))groups.set(category,{category,count:0,paths:new Set(),pathless:0});
    const group=groups.get(category);group.count++;
    const path=item.toolPath||item.subject;
    if(['read','write','edit'].includes(category)){if(path)group.paths.add(path);else group.pathless++;}
  }
  return {thoughts:items.filter(x=>x.kind==='thought').map(x=>({type:'thinking',...(x.title?.trim()?{title:x.title}:{}),start_timestamp:x.timestamp,stop_timestamp:x.thoughtEndedAt})),groups:[...groups.values()].sort((a,b)=>b.count-a.count).slice(0,3).map(x=>({category:x.category,count:x.paths.size||x.pathless?x.paths.size+x.pathless:x.count}))};
}
// Original tg/eg activity selection: prose is Writing, never a second Thinking
// state. Waiting/approval/stopping take priority over an earlier thought block.
export function turnStatusState(turn,snapshot) {
  const last=turn.items.at(-1),tool=turn.tools.findLast(x=>x.pending);
  if(snapshot.cancelling)return {phase:'stopping',label:'Stopping…'};
  if(snapshot.questions?.length)return {phase:'question',label:'Waiting for your answer…'};
  if(snapshot.awaitingApproval)return {phase:'approval',label:'Waiting for your approval…'};
  if(tool)return {phase:'tool',tool,startedAt:tool.timestamp??snapshot.startedAt};
  if(last?.kind==='assistant'&&last.text)return {phase:'writing',label:'Writing…',startedAt:last.timestamp??snapshot.startedAt};
  return {phase:'thinking',label:'Thinking…',startedAt:last?.kind==='thought'?last.timestamp??snapshot.startedAt:snapshot.startedAt};
}
// Pi names differ from Claude's Read/Write/Bash names. Adapt the schema,
// keeping the original M status messages (c8af22d2e) and real file subjects.
export function toolStatusMessage(item) {
  if(item.skill)return {defaultMessage:'Using a skill…'};
  if(item.toolName==='image_generate')return {defaultMessage:'Creating image…'};
  if(item.toolName==='memory')return {defaultMessage:item.memoryAction==='view'||item.memoryAction==='read'?'Reading memory…':item.memoryAction==='add'?'Creating memory…':'Updating memory…'};
  const files={read_file:['Reading {fileName}…','Reading a file…'],write_file:['Creating {fileName}…','Creating a file…'],patch:['Editing {fileName}…','Editing a file…']};
  if(files[item.toolName])return {defaultMessage:files[item.toolName][item.subject?0:1],values:{fileName:item.subject}};
  const messages={search_files:'Searching files…',web_search:'Searching the web…',web_extract:'Reading a page…',web_fetch:'Reading a page…',fetch_url:'Reading a page…',browser_navigate:'Reading a page…',browser_open:'Reading a page…',browser_get_page:'Reading a page…',terminal:'Running a command…',process:'Running a command…',execute_code:'Running code…',delegate_task:'Multitasking…',todo:'Updating the plan…'};
  return {defaultMessage:messages[item.toolName]||'Using {toolName}…',values:{toolName:item.toolName||item.title}};
}
export function visibleActivity(items, expanded, active, maxVisible=3) {
  if (expanded) return items.filter(x=>!x.question&&!x.widget);
  if (!active) return [];
  return items.filter(x=>x.kind==='tool'&&!x.question&&!x.widget).slice(-maxVisible);
}
const URL_PATTERN=/https?:\/\/[^\s)'"<>]+/i;
export function pageURL(item) {
  if (!item || item.kind!=='tool' || item.question || item.skill) return null;
  if(item.toolName==='web_search')return {href:'',host:'',pending:!!item.pending,search:true};
  const named=['web_extract','web_fetch','fetch_url','browser_navigate','browser_open','browser_get_page'].includes(item.toolName);
  // A URL in terminal output, a local filename or a search result is not the
  // page the tool visited. Use the preserved input first; legacy web rows can
  // recover an explicit URL from their title, never fabricate one from a name.
  if(!named)return null;
  const match=(item.webURL||item.subject||'').match(URL_PATTERN);
  const href=match?match[0].replace(/[.,，。]+$/,''):'';
  let host='';
  try { host=href?new URL(href).hostname.replace(/^www\./,''):''; } catch {}
  return {href,host,pending:!!item.pending,search:item.toolName==='web_search'&&!href};
}
export function pageURLs(item) {
  const first=pageURL(item);
  if(!first||first.search||!Array.isArray(item.webURLs))return first?[first]:[];
  const seen=new Set(),pages=[];
  for(const url of item.webURLs){
    const page=pageURL({...item,webURL:url});
    if(page?.href&&!seen.has(page.href)){seen.add(page.href);pages.push(page);}
  }
  return pages.length?pages:[first];
}
export function activityHeading(items, active) {
  const text=summarize(items);
  return text==='Thinking'&&!active?'Thought process':text;
}
export function summarize(items) {
  const tools = items.filter(x=>x.kind==='tool'&&!x.question);
  // Original activity header: "Read 2 pages, searched files, ran a command".
  const pages=tools.flatMap(pageURLs).filter(x=>!x.search).length;
  const files=tools.filter(x=>x.toolName==='read_file'&&!x.skill&&!pageURL(x)).length;
  const searchedFiles=tools.some(x=>x.toolName==='search_files');
  const searchedWeb=tools.some(x=>x.toolName==='web_search');
  const commands=tools.filter(x=>x.toolName==='terminal'||x.toolName==='process').length;
  const created=tools.filter(x=>x.toolName==='write_file').length;
  const edited=tools.filter(x=>x.toolName==='patch').length;
  const skills=tools.filter(x=>x.skill&&x.toolName!=='skills_list').length;
  const parts=[];
  if (pages) parts.push(pages===1?'Read a page':`Read ${pages} pages`);
  if (files) parts.push(files===1?'Read a file':`Read ${files} files`);
  if (created) parts.push(created===1?'Created a file':`Created ${created} files`);
  if (edited) parts.push(edited===1?'Edited a file':`Edited ${edited} files`);
  if (skills) parts.push(skills===1?'Loaded a skill':`Loaded ${skills} skills`);
  if (searchedFiles) parts.push('searched files');
  if (searchedWeb) parts.push('searched the web');
  if (commands===1) parts.push('ran a command');
  else if (commands) parts.push(`ran ${commands} commands`);
  if (!parts.length && tools.length) parts.push(tools.length===1?'used a tool':`used ${tools.length} tools`);
  if (!parts.length) return 'Thinking';
  const head=parts[0][0].toUpperCase()+parts[0].slice(1);
  const rest=parts.slice(1).map(part=>part[0].toLowerCase()+part.slice(1));
  return [head,...rest].join(', ');
}
export function toolGlyph(item) {
  if(item.skill) return 'Scroll';
  return ({read_file:'Code',search_files:'Search',write_file:'File',patch:'Edit',web_search:'Search',web_extract:'Globe',browser_navigate:'Globe',todo:'Checklist',terminal:'Terminal',execute_code:'Code'})[item.toolName]||'Tool';
}
export function appendedText(previous,next) {
  return next.startsWith(previous) ? {replace:false,text:next.slice(previous.length)} : {replace:true,text:next};
}
export function safeLink(href) {
  try { const u=new URL(href); return ['https:','http:','mailto:'].includes(u.protocol)?u.href:null; } catch { return null; }
}
export function linkedFile(href, files=[]) {
  if(typeof href!=='string'||!href) return undefined;
  const clean=href.startsWith('sandbox:/')?href.slice('sandbox:'.length):href;
  const match=value=>files.find(file=>file.href===value||file.path===value||file.name===value||'./'+file.name===value||(file.relativePath&&(file.relativePath===value||'./'+file.relativePath===value)));
  const literal=match(clean);
  if(literal) return literal;
  try {
    const url=new URL(clean);
    if(url.protocol==='file:'&&!url.host){
      const path=decodeURIComponent(url.pathname);
      return files.find(file=>file.path===path);
    }
  } catch {
    if(clean.includes('%')&&!/^(?:[/\\]|[a-z][a-z0-9+.-]*:)/i.test(clean)){
      try { return match(decodeURIComponent(clean)); } catch {}
    }
  }
}

// Code preserves narration/tool order. Cowork's condensed activity projection
// is deliberately separate, including when a thought precedes a clarification.
export function codeRows(items, mode='normal') {
  return items.filter(item=>item.kind!=='thought'||mode!=='normal');
}
// Tool groups cover consecutive wire calls, without crossing narration,
// thoughts, questions or application widgets.
export function codeBlocks(items,mode='normal') {
  const blocks=[];
  for(const item of codeRows(items,mode)){
    const tool=item.kind==='tool'&&!item.widget&&!item.question;
    if(tool&&blocks.at(-1)?.kind==='tools')blocks.at(-1).items.push(item);
    else blocks.push({id:item.id,kind:tool?'tools':'item',items:[item]});
  }
  return blocks;
}
export function codeWorkingLabel({elapsed=0,submitting=false,cancelling=false,question=false,approval=false,tool=false,thinking=false}) {
  if(cancelling)return 'Stopping…';
  if(question)return 'Waiting for your answer…';
  if(approval)return 'Waiting for your approval…';
  if(submitting)return 'Starting session…';
  if(tool)return 'Running tools…';
  if(!thinking)return 'Waiting for response…';
  return elapsed>=60?'Almost done thinking…':elapsed>=45?'Thinking some more…':elapsed>=30?'Thinking more…':elapsed>=15?'Still thinking…':'Thinking…';
}
// ACP does not report live generated token usage. This explicitly labelled
// approximation is based only on received text, and never context occupancy.
export function streamingTokenEstimate(items) {
  const text=items.filter(x=>x.kind==='assistant'||x.kind==='thought').map(x=>x.text||'').join('');
  const cjk=(text.match(/[\u2e80-\u9fff\uac00-\ud7af\uf900-\ufaff]/g)||[]).length;
  return Math.ceil(cjk+(text.length-cjk)/4);
}

// A voice handoff is a live attachment to the spoken response. Keep its current
// receipt after the acknowledgement while ordinary tools retain chronology.
export function voiceTurnSegments(segments) {
 const handoffs=segments.filter(segment=>segment.kind==='widget'&&segment.items[0]?.widget?.type==='background_tasks');
 return handoffs.length?[...segments.filter(segment=>!handoffs.includes(segment)),...handoffs]:segments;
}
