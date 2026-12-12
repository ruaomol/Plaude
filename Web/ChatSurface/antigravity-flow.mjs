import {classifyStep} from './provider-renderer-shared.mjs';
import {getInterfaceLocale, ui} from './localization.mjs';
import {registeredAntigravityFile} from './antigravity-file.mjs';

// ACP does not expose the Hub executionId. Visible narration and actual
// interaction boundaries delimit the ordered work that ACP does expose.
export function antigravityBlocks(items) {
  const blocks=[];
  let work=[];
  const flush=()=>{
    if(work.length===0)return;
    blocks.push({id:work[0].id,kind:'work',items:work});
    work=[];
  };
  for(const item of items){
    if(item.kind==='control'||((item.kind==='thought'||item.kind==='assistant')&&!item.text?.trim()&&!item.title?.trim()))continue;
    if(item.kind==='thought'||item.kind==='tool'&&!item.question&&(!item.widget||['plan','tasks'].includes(item.widget.type))){
      work.push(item);
    }else{
      flush();
      blocks.push({id:item.id,kind:'item',item});
    }
  }
  flush();
  return blocks;
}

export function antigravityWorkDuration(items) {
  const starts=items.map(item=>item.timestamp).filter(Number.isFinite);
  if(starts.length===0)return null;
  const start=starts[0];
  const end=items.reduce((latest,item)=>Math.max(latest,...[item.timestamp,item.toolEndedAt,item.thoughtEndedAt].filter(Number.isFinite)),start);
  return end>start?end-start:null;
}

export function antigravityDurationLabel(duration, locale=getInterfaceLocale()) {
  if(!Number.isFinite(duration)||duration<=0)return '';
  const seconds=Math.max(1,Math.floor(duration/1000));
  const minutes=Math.floor(seconds/60);
  const hours=Math.floor(minutes/60);
  const days=Math.floor(hours/24);
  const units=locale==='zh-CN'?[' 秒',' 分',' 小时',' 天']:locale==='ja-JP'?['秒','分','時間','日']:['s','m','h','d'];
  if(days)return `${days}${units[3]} ${hours%24}${units[2]} ${minutes%60}${units[1]}`;
  if(hours)return `${hours}${units[2]}`+(minutes%60?` ${minutes%60}${units[1]}`:'');
  if(minutes)return `${minutes}${units[1]}`;
  return `${seconds}${units[0]}`;
}

export function antigravityTool(item) {
  const step=classifyStep(item);
  const locations=item.toolLocations?.length?item.toolLocations:item.toolPath?[{path:item.toolPath}]:[];
  const label=item.label?.trim()||item.title?.trim();
  const description=item.providerToolDescription?.trim()||
    (label&&!/^[a-z]+[_-][a-z0-9_-]+$/i.test(label)&&!['terminal','Run command','Running command',step.command].includes(label)
      &&label!=='Run '+step.command?label:'');
  return {...step,locations,description,diffStats:item.providerDiffStats||step.diffStats};
}

export function antigravityToolSummary(tools) {
  const finished=tools.filter(tool=>tool.status==='done');
  const explored=finished.filter(tool=>tool.category!=='terminal'&&tool.category!=='edit');
  const paths=new Set(explored.flatMap(tool=>tool.locations.map(file=>file.path)));
  const commands=finished.filter(tool=>tool.category==='terminal').length;
  const edits=finished.filter(tool=>tool.category==='edit');
  const changes=new Set(edits.flatMap(tool=>tool.locations.map(file=>file.path)));
  const phrases=[];
  if(explored.length)phrases.push(ui(paths.size===1?'浏览了文件':paths.size>1?'浏览了多个文件':'浏览了工作区'));
  if(commands)phrases.push(ui(commands===1?'运行了命令':'运行了多条命令'));
  if(edits.length)phrases.push(ui(changes.size>1?'编辑了多个文件':'编辑了文件'));
  if(phrases.length===0)return ui('已结束');
  if(getInterfaceLocale()==='en-US')return phrases.map((phrase,index)=>index?phrase[0].toLowerCase()+phrase.slice(1):phrase).join(', ');
  return phrases.join(ui('，'));
}

export function antigravityChanges(items, files) {
  const changes=new Map();
  for(const item of items){
    if(item.kind!=='tool')continue;
    const info=antigravityTool(item);
    if(info.category!=='edit'||info.status!=='done')continue;
    const unambiguous=info.locations.length===1?info.diffStats:null;
    const patches=item.providerDiffs?.length?item.providerDiffs:info.locations.map(({path})=>({
      path,preview:unambiguous?item.detail:undefined,...unambiguous
    }));
    for(const {path, preview, added, removed} of patches){
      if(!path)continue;
      const file=registeredAntigravityFile(path,files);
      const key=file?.path||path;
      const change=changes.get(key)||{id:key,path,fileID:file?.id};
      if(Number.isFinite(added)&&Number.isFinite(removed)){
        change.added=(change.added??0)+added;
        change.removed=(change.removed??0)+removed;
      }
      if(preview)change.diff=change.diff?`${change.diff}\n${preview}`:preview;
      changes.set(key,change);
    }
  }
  return [...changes.values()];
}
