import {pageURL,toolDetailSections,terminalOutputText} from './model.mjs';

export function providerCodeBlocks(items=[]) {
  const blocks=[];
  for(const item of items){
    if(item.kind==='control')continue;
    if(item.kind==='thought'){
      if(!item.text?.trim()&&!item.title?.trim())continue;
      blocks.push({id:item.id,kind:'thought',item});
      continue;
    }
    const isTool=item.kind==='tool'&&!item.widget&&!item.question;
    if(isTool){
      if(blocks.at(-1)?.kind==='tools')blocks.at(-1).items.push(item);
      else blocks.push({id:item.id,kind:'tools',items:[item]});
      continue;
    }
    blocks.push({id:item.id,kind:'item',item});
  }
  return blocks;
}

export function thoughtDurationSeconds(item) {
  if(item?.timestamp==null||item.thoughtEndedAt==null)return null;
  const start=Number(item.timestamp),end=Number(item.thoughtEndedAt);
  if(Number.isFinite(start)&&Number.isFinite(end)&&end>=start){
    const secs=Math.round((end-start)/1000);
    return secs>=1?secs:null;
  }
  return null;
}

export function thoughtPreviewLine(item) {
  if(item?.title?.trim())return item.title.trim();
  const text=String(item?.text||'').trim();
  if(!text)return '';
  const first=text.split(/\r?\n/).find(line=>line.trim())||'';
  return first.replace(/^#+\s*/,'').replace(/\*\*/g,'').trim().slice(0,88);
}

function unwrapDiffFence(text='') {
  const trimmed=String(text||'').trim();
  const match=trimmed.match(/^```(?:diff)?\r?\n([\s\S]*?)\r?\n```$/);
  return {body:match?match[1]:trimmed,fencedDiff:/^```diff\b/i.test(trimmed)};
}

export function extractDiffStats(text='') {
  const {body,fencedDiff}=unwrapDiffFence(text);
  if(!body)return null;
  const lines=body.split(/\r?\n/);
  let added=0,removed=0,hasHunk=fencedDiff;
  for(const line of lines){
    if(line.startsWith('@@ '))hasHunk=true;
    else if(line.startsWith('+++ ')||line.startsWith('--- '))hasHunk=true;
    else if(line.startsWith('+')&&!line.startsWith('+++'))added++;
    else if(line.startsWith('-')&&!line.startsWith('---'))removed++;
  }
  if(!hasHunk&&(added===0||removed===0))return null;
  if(added===0&&removed===0)return null;
  return {added,removed};
}

export function splitPath(pathValue='') {
  const clean=String(pathValue||'').trim();
  if(!clean)return {fileName:'',dirPath:'',ext:''};
  const parts=clean.split('/').filter(Boolean);
  const fileName=parts.at(-1)||clean;
  const dirPath=parts.length>1?parts.slice(0,-1).join('/'):'';
  const dot=fileName.lastIndexOf('.');
  const ext=dot>0&&dot<fileName.length-1?fileName.slice(dot+1).toUpperCase().slice(0,6):'';
  return {fileName,dirPath,ext};
}

export function classifyStep(item) {
  const name=String(item?.toolName||'').toLowerCase();
  const nativeKind=item?.providerToolKind;
  const nativeCategory={execute:'terminal',edit:'edit',delete:'edit',move:'edit',read:'read',search:'read',fetch:'web'}[nativeKind];
  const status=item?.pending?'busy':item?.status==='failed'?'failed':['cancelled','stopped'].includes(item?.status)?'cancelled':'done';
  const pathRaw=item?.toolPath||item?.subject||'';
  const pathInfo=splitPath(pathRaw);

  if(item?.skill||name==='skill_view'||name==='skills_list'){
    return {
      category:'skill',
      status,
      skillName:item?.subject||pathInfo.fileName||item?.label||'Skill',
      ...pathInfo
    };
  }
  if(nativeCategory==='terminal'||!nativeCategory&&(['terminal','process','execute_code'].includes(name)||name.includes('shell')||name.includes('command'))){
    const cmd=String(item?.command||item?.subject||'').trim();
    const output=terminalOutputText(item?.detail||'');
    return {
      category:'terminal',
      status,
      command:cmd,
      output,
      isCode:name==='execute_code'
    };
  }
  if(nativeCategory==='edit'||!nativeCategory&&(['patch','write_file'].includes(name)||name.includes('edit')||name.includes('write')||name.includes('replace'))){
    const diffStats=extractDiffStats(item?.detail)||extractDiffStats(item?.request);
    return {
      category:'edit',
      status,
      isCreate:name==='write_file',
      nativeKind,
      diffStats,
      ...pathInfo
    };
  }
  if(nativeCategory==='read'||!nativeCategory&&(['read_file','search_files'].includes(name)||name.includes('read')||name.includes('grep')||name.includes('find')||name.includes('list'))){
    return {
      category:'read',
      status,
      isSearch:nativeKind==='search'||name==='search_files'||name.includes('grep')||name.includes('find'),
      ...pathInfo
    };
  }
  const page=pageURL(item);
  if(nativeCategory==='web'||page||name.includes('web')||name.includes('browser')||name.includes('fetch')){
    return {
      category:'web',
      status,
      webHref:page?.href||'',
      webHost:page?.host||'',
      isSearch:Boolean(page?.search||name==='web_search')
    };
  }
  if(name==='delegate_task'||name.includes('agent')||name.includes('subagent')||name.includes('spawn')){
    return {
      category:'subagent',
      status,
      target:item?.subject||item?.label||name
    };
  }
  if(name==='todo'||name.includes('plan')){
    return {
      category:'task',
      status,
      target:item?.subject||item?.label||name
    };
  }
  return {
    category:'tool',
    status,
    target:item?.subject||item?.label||name,
    ...pathInfo
  };
}

export function stepDetailSections(item, info) {
  if(!item)return [];
  const kind=info?.category==='terminal'?(info.isCode?'code':'bash'):'tool';
  return toolDetailSections(item,kind);
}

export function summarizeProviderSteps(items=[], uiFn=(s)=>s) {
  let commands=0,edits=0,reads=0,skills=0,webs=0,agents=0,others=0;
  let totalAdded=0,totalRemoved=0;
  for(const item of items){
    const info=classifyStep(item);
    if(info.category==='terminal')commands++;
    else if(info.category==='edit'){
      edits++;
      if(info.diffStats){totalAdded+=info.diffStats.added;totalRemoved+=info.diffStats.removed;}
    }
    else if(info.category==='read')reads++;
    else if(info.category==='skill')skills++;
    else if(info.category==='web')webs++;
    else if(info.category==='subagent')agents++;
    else others++;
  }
  const parts=[];
  if(commands)parts.push(uiFn('执行了 {count} 条命令',{count:commands}));
  if(edits)parts.push(uiFn('修改了 {count} 个文件',{count:edits}));
  if(reads)parts.push(uiFn('读取了 {count} 项文件',{count:reads}));
  if(skills)parts.push(uiFn('调用了 {count} 项技能',{count:skills}));
  if(webs)parts.push(uiFn('检索了 {count} 次网页',{count:webs}));
  if(agents)parts.push(uiFn('协作了 {count} 个子代理',{count:agents}));
  if(!parts.length||others&&parts.length<2)parts.push(uiFn('使用了 {count} 个工具',{count:others||items.length}));
  return {
    summary:parts.slice(0,3).join(' · '),
    totalCount:items.length,
    totalAdded,
    totalRemoved
  };
}

export function parseDiffPreview(text='') {
  const {body,fencedDiff}=unwrapDiffFence(text);
  if(!body)return null;
  const lines=body.split(/\r?\n/);
  const hasDiff=fencedDiff||lines.some(l=>l.startsWith('@@ ')||l.startsWith('+++ ')||l.startsWith('--- '));
  if(!hasDiff)return null;
  return lines.slice(0,120).map((line,index)=>({
    id:index,
    text:line,
    kind:line.startsWith('@@ ')?'hunk':line.startsWith('+++ ')||line.startsWith('--- ')?'meta':line.startsWith('+')?'add':line.startsWith('-')?'del':'ctx'
  }));
}
