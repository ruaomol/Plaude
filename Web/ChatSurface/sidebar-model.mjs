const date=value=>typeof value==='number'?(value<1e12?value*1000:value):Date.parse(value)||0;
const callOwned=row=>!!row.callParentID && row.callParentID!==row.id;
const historyType=row=>callOwned(row)?'task':row.type||'chat';
const companionRoot=row=>row?.type==='companion'||row?.type==='call';
const historyCategories=()=>[{id:'daily',labelKey:'日常',icon:'Chat',rows:[]},
 {id:'companion',labelKey:'桌宠',icon:'Smiley',rows:[]},
 {id:'calls',labelKey:'通话',icon:'Phone',rows:[]},
 {id:'bots',label:'Bot',icon:'Bot',rows:[]},
 {id:'code-history',label:'Code',icon:'Code',rows:[]}];

// Filter individual histories first, then restore the conversation that owns each task.
// Worker execution mode and workspace never determine history ownership.
function historyRows(sessions,settings,now,locale){
 const type=settings.type||'all',status=settings.status||'active',activity=Number(settings.activity)||0,sort=settings.sort||'recency';
 const rows=new Map(sessions.map(row=>[row.id,{...row,type:historyType(row),children:[]}]));
 const matching=[...rows.values()].filter(row=>{
  const parent=callOwned(row)?rows.get(row.callParentID):null;
  const ownerType=parent?.type==='companion'?'companion':'call';
  return (type==='all'||row.type===type||callOwned(row)&&type===ownerType)&&(status==='all'||(status==='archived')===!!row.archived)&&(!activity||row.pinned||date(row.updatedAt)>=now-activity*86400000);
 });
 const order=(a,b)=>{
  if(!!a.pinned!==!!b.pinned)return a.pinned?-1:1;
  const result=sort==='alpha'?a.title.localeCompare(b.title,locale,{numeric:true,sensitivity:'base'}):sort==='created'?date(b.createdAt)-date(a.createdAt):date(b.updatedAt)-date(a.updatedAt);
  return result||a.id.localeCompare(b.id);
 };
 const roots=new Map();
 for(const row of matching){
  const parent=callOwned(row)?rows.get(row.callParentID):null;
  if(companionRoot(parent)){
   parent.children.push(row);roots.set(parent.id,parent);
  }else roots.set(row.id,row); // Missing/deleted parent: still call-owned, never Code.
 }
 for(const row of roots.values())row.children.sort(order);
 return [...roots.values()].sort((a,b)=>{
  if(sort!=='recency')return order(a,b);
  const recent=row=>Math.max(date(row.updatedAt),...row.children.map(child=>date(child.updatedAt)));
  if(!!a.pinned!==!!b.pinned)return a.pinned?-1:1;
  return recent(b)-recent(a)||a.id.localeCompare(b.id);
 });
}

export function projectSidebar(sessions,settings={},now=Date.now(),locale='zh-CN'){
 const group=settings.group||'none',groups=new Map();
 for(const row of historyRows(sessions,settings,now,locale)){let id='all',label='',icon;
  if(group==='none'||group==='type'){
   id=row.type==='code'||row.type==='task'?'code-history':'daily';label=id==='daily'?'日常':'Code';icon=id==='daily'?'Chat':'Code';
  }else if(group==='date'){const day=new Date(date(row.updatedAt)),today=new Date(now);today.setHours(0,0,0,0);day.setHours(0,0,0,0);const days=Math.round((today-day)/86400000);id=days<=0?'today':days===1?'yesterday':days<7?'week':'older';label=({today:'今天',yesterday:'昨天',week:'过去 7 天',older:'更早'})[id];}
  else if(group==='unread'){id=row.unread?'unread':'read';label=row.unread?'未读':'已读';}
  else if(group==='project'){id=row.project||'';label=row.projectName||'无项目';}
  else if(group==='custom'){id=row.group||'';label=row.group||'未分组';}
  if(row.pinned&&!['none','type'].includes(group)){id='pinned';label='已置顶';}
  if(row.type==='companion'){id='companion';label='桌宠';icon='Smiley';}
  else if(row.type==='call'||callOwned(row)){id='calls';label='通话';icon='Phone';}
  else if(row.type==='bot'){id='bots';label='Bot';icon='Bot';}
  const translated=id==='companion'||id==='calls'||id==='daily'||group==='date'||group==='unread'||id==='pinned'||group==='project'&&!row.projectName||group==='custom'&&!row.group;
  if(!groups.has(id))groups.set(id,{id,label,labelKey:translated?label:undefined,icon,rows:[]});groups.get(id).rows.push(row);
 }
 return [...groups.values()];
}

export function projectChatSidebar(sessions,settings={},now=Date.now(),locale='zh-CN') {
 const projected=projectSidebar(sessions,{...settings,group:'none'},now,locale);
 const groups=historyCategories();
 for(const group of projected)groups.find(item=>item.id===group.id).rows=group.rows;
 return groups.filter(group=>group.rows.length);
}

// Only independent Code conversations belong to Code/project folders.
// A companion conversation and its workers form one branch in both workspace modes.
export function projectCodeSidebar(sessions,projects=[],settings={},now=Date.now(),locale='zh-CN') {
 const rows=projectSidebar(sessions,{...settings,group:'none'},now,locale).flatMap(group=>group.rows);
 const groups=new Map(historyCategories().map(group=>[group.id,{...group,project:false}]));
 for(const project of projects)if(project.path&&!groups.has(project.path))groups.set(project.path,{id:project.path,label:project.name,rows:[],project:true});
 for(const row of rows){
  if(row.type==='companion'){groups.get('companion').rows.push(row);continue;}
  if(row.type==='call'||callOwned(row)){groups.get('calls').rows.push(row);continue;}
  if(row.type==='chat'){groups.get('daily').rows.push(row);continue;}
  if(row.type==='bot'){groups.get('bots').rows.push(row);continue;}
  if(!row.project){groups.get('code-history').rows.push(row);continue;}
  const id=row.project;
  if(!groups.has(id))groups.set(id,{id,label:row.projectName||id.split('/').pop(),rows:[],project:true});
  groups.get(id).rows.push(row);
 }
 // Workspaces are persistent navigation; history categories need real rows.
 return [...groups.values()].filter(group=>group.project||group.rows.length);
}

// Sections organize independent Code conversations. A voice-call worker keeps
// its actual parent, even when old metadata still contains a group name.
export function projectCodeSections(sessions,projects=[],settings={},now=Date.now(),locale='zh-CN',sections=[]) {
 const base=(settings.group||'project')==='project'?projectCodeSidebar(sessions,projects,settings,now,locale):projectSidebar(sessions,settings,now,locale);
 const custom=new Map(sections.map(name=>[name,{id:'section:'+name,label:name,section:name,rows:[],project:false}]));
 for(const group of base)group.rows=group.rows.filter(row=>{
  if(row.type!=='code'||callOwned(row)||!row.group)return true;
  if(!custom.has(row.group))custom.set(row.group,{id:'section:'+row.group,label:row.group,section:row.group,rows:[],project:false});
  custom.get(row.group).rows.push(row);return false;
 });
 const groups=[...custom.values(),...base.filter(group=>group.project||group.rows.length)];
 const entries=new Map(groups.flatMap(group=>group.rows).filter(row=>row.type==='code').map(row=>[row.id,row]));
 // Durable work-session parentage is independent of section/project membership.
 // Reject cycles and keep an orphan accessible when its parent was deleted.
 for(const group of groups)group.rows=group.rows.filter(row=>{
  if(row.type!=='code'||!row.workParentID)return true;
  const parent=entries.get(row.workParentID);if(!parent||parent===row)return true;
  const seen=new Set([row.id]);let ancestor=parent;
  while(ancestor){if(seen.has(ancestor.id))return true;seen.add(ancestor.id);ancestor=entries.get(ancestor.workParentID);}
  parent.children.push(row);return false;
 });
 return groups.filter(group=>group.section||group.project||group.rows.length);
}
