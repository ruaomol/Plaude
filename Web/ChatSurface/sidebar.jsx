import {DuetSidebarIcon} from '../../Resources/Reference/DuetReact/main-channel-mark.mjs';
import {LoadingMark} from './loading.jsx';
import {setInterfaceLocale,ui} from './localization.mjs';
import {ReferenceLocale} from './reference-locale.jsx';
import React,{useState,useRef,useEffect,useLayoutEffect,useContext,createContext} from 'react';
import {createRoot} from 'react-dom/client';
import {qa as Menu,cl as Button,Hl as Icon,Ci as SegmentedControl,Oc as Tooltip} from '@reference/sidebar-ui';
import {SidebarRow,groupLabel,RowMenuButton,NavigationList,SettledMark,StatusAction,StatusDot} from '@reference/sidebar-rows';
import {FilterSubmenu} from '@reference/sidebar-filter';
import {projectSidebar,projectChatSidebar,projectCodeSidebar} from './sidebar-model.mjs';
import {AccountDocument} from './account-documents.jsx';
import {DesktopCodeSidebar,DesktopCodePopup} from './desktop-sidebar.jsx';
import {BotNavigation} from './bot-navigation.jsx';
import {BotRailPreview} from './bot-rail-preview.jsx';
import {WorkspaceModeControl,WorkspaceSidebarTransition,BotModeIcon} from './workspace-navigation.jsx';
import {SidebarIcon} from './sidebar-icon.jsx';
import {SidebarMobileRemote} from './sidebar-mobile-remote.jsx';
import {BotAvatar,BotGroupAvatar} from './bot-avatar.jsx';
import {Spark} from './spark.jsx';
import {AntigravityPermissionsMenu,AntigravityPermissionsTrigger} from './antigravity-permissions.jsx';
import {CodexPermissionsMenu,CodexPermissionsTrigger} from './codex-permissions.jsx';

const bridge=(action,value,extra={})=>window.webkit?.messageHandlers?.sidebar?.postMessage({action,value,...extra});
const PopupActionContext=createContext(bridge);
let popupTrigger;
window.plaudeSidebarRestoreFocus=()=>{const target=popupTrigger?.matches('button,[tabindex]')?popupTrigger:popupTrigger?.querySelector('button');if(target?.isConnected)target.focus({preventScroll:true});};
window.addEventListener('error',event=>bridge('rendererError',String(event.error?.message||event.message).slice(0,1000)));
let update,command;
window.plaudeSidebarUpdate=value=>{setInterfaceLocale(value.locale||'zh-CN');update?.(value);};
window.plaudeSidebarCommand=value=>command?.(value);
function anchorFor(event){popupTrigger=event.currentTarget;const r=event.currentTarget.getBoundingClientRect();return {x:r.x,y:r.y,width:r.width,height:r.height};}
const filterOptions={
 type:[['all','全部'],['chat','对话'],['companion','桌宠'],['call','通话'],['task','任务'],['code','Code'],['bot','Bot']],
 status:[['active','未归档'],['archived','已归档'],['all','全部']],
 activity:[['1','1 天'],['3','3 天'],['7','7 天'],['30','30 天'],['0','全部']],
 group:[['date','日期'],['type','类型'],['project','项目'],['unread','未读'],['custom','自定义分组'],['none','无']],
 sort:[['alpha','名称'],['created','创建日期'],['recency','最近活动']]
};
function FilterContents({snapshot}) {
 const settings=snapshot.settings||{};
 const choose=(key,value)=>bridge('filter',value,{key});
 return <>
  <FilterSubmenu label={ui("类型")} options={filterOptions.type.map(([id,label])=>[id,ui(label)])} value={settings.type||'all'} onChange={value=>choose('type',value)} active={settings.type!=='all'}/>
  <FilterSubmenu label={ui("状态")} options={filterOptions.status.map(([id,label])=>[id,ui(label)])} value={settings.status||'active'} onChange={value=>choose('status',value)} active={settings.status!=='active'}/>
  <FilterSubmenu label={ui("最近活动")} options={(snapshot.activityOptions||filterOptions.activity).map(([id,label])=>[id,ui(label)])} value={String(settings.activity||0)} onChange={value=>choose('activity',value)} active={!!settings.activity}/>
  <Menu.Separator/>
  <FilterSubmenu label={ui("分组依据")} options={filterOptions.group.map(([id,label])=>[id,ui(label)])} value={settings.group||'none'} onChange={value=>choose('group',value)} separatorBefore="none"/>
  <FilterSubmenu label={ui("排序依据")} options={filterOptions.sort.map(([id,label])=>[id,ui(label)])} value={settings.sort||'recency'} onChange={value=>choose('sort',value)}/>
  {Object.entries(settings).some(([key,value])=>value!==({type:'all',status:'active',activity:0,group:'none',sort:'recency'})[key])&&<><Menu.Separator/><Menu.Item onClick={()=>bridge('filter','reset',{key:'reset'})}>{ui("恢复默认设置")}</Menu.Item></>}
 </>;
}
function RowContents({snapshot}){
 const bridge=useContext(PopupActionContext);
 const row=snapshot.row;
 if(row.type==='bot')return <Menu.Item icon={row.unread?'Eye':'EyeSlash'} onClick={()=>bridge('rowAction','unread',{id:row.id})}>{ui(row.unread?'标记为已读':'标记为未读')}</Menu.Item>;
 return <>
  <Menu.Item icon="Tabs" onClick={()=>bridge('rowAction',row.opened?'workspaceRemove':'workspace',{id:row.id})}>{ui(row.opened?'从顶栏移出':'在顶栏打开')}</Menu.Item>
  {snapshot.mode==='code'&&row.type==='code'&&<Menu.Submenu><Menu.SubmenuTrigger icon="Folder" disabled={row.running||row.awaiting}>{ui('移到项目')}</Menu.SubmenuTrigger><Menu.Popup side="right" align="start" className="min-w-[200px]">
   <Menu.Item checked={!row.project} onClick={()=>bridge('moveProject','',{id:row.id})}>Code</Menu.Item>
   {(snapshot.projects||[]).map(project=><Menu.Item key={project.path} checked={row.project===project.path} onClick={()=>bridge('moveProject',project.path,{id:row.id})}>{project.name}</Menu.Item>)}
  </Menu.Popup></Menu.Submenu>}
  <Menu.Separator/>
  <Menu.Item icon="Pin" onClick={()=>bridge('rowAction','pin',{id:row.id})}>{ui(row.pinned?'取消置顶':'置顶')}</Menu.Item>
  <Menu.Item icon={row.unread?'Eye':'EyeSlash'} onClick={()=>bridge('rowAction','unread',{id:row.id})}>{ui(row.unread?'标记为已读':'标记为未读')}</Menu.Item>
  <Menu.Item icon="Edit" shortcut="r" onClick={()=>bridge('rowAction','rename',{id:row.id})}>{ui("重命名")}</Menu.Item>
  <Menu.Separator/>
  <Menu.Item icon="Archive" shortcut="a" onClick={()=>bridge('rowAction','archive',{id:row.id})}>{ui(row.archived?'取消归档':'归档')}</Menu.Item>
  <Menu.Item icon="Trash" shortcut="d" tone="danger" onClick={()=>bridge('rowAction','delete',{id:row.id})}>{ui("删除")}</Menu.Item>
 </>;
}
function AccountContents({snapshot}){
 const bridge=useContext(PopupActionContext);
 const action=value=>bridge('account',value);
 return <>
  <Menu.Header className="truncate font-normal">{ui('Plaude')}</Menu.Header>
  <Menu.Item icon="Settings" shortcut="cmd+," onClick={()=>action('settings')}>{ui("设置")}</Menu.Item>
  <Menu.Item icon="Globe" onClick={()=>action('language')}>{ui("语言")}</Menu.Item>
  <Menu.Separator/>
  <Menu.Item icon="Info" trailing={<Icon name="ArrowOutSquare" size="sm"/>} onClick={()=>action('pi')}>{ui("关于 Pi")}</Menu.Item>
  <Menu.Separator/><Menu.Item icon="Keyboard" shortcut="cmd+/" onClick={()=>action('shortcuts')}>{ui("键盘快捷键")}</Menu.Item>
 </>;
}
const codexPolicies=[
 {id:'on-request',preset:'request',enabled:true},
 {id:'guardian-approvals',preset:'guardian',enabled:true},
 {id:'never',preset:'full-access',enabled:true}
];
function ApprovalContents({snapshot}){
 const bridge=useContext(PopupActionContext);
 if(snapshot.antigravityMode)return <AntigravityPermissionsMenu options={snapshot.antigravityPresets}
  selected={snapshot.antigravityPreset} defaultPreset={snapshot.antigravityDefaultPreset}
  scopeLabel="Project-specific permissions" defaultDescription={ui('新项目默认使用此权限模式')}
  disabled={snapshot.antigravityPermissionDisabled}
  onChoose={id=>bridge('approval',id,{provider:'antigravity',menuID:snapshot.popupID})}/>;
 if(snapshot.codexMode)return <CodexPermissionsMenu options={codexPolicies} selected={snapshot.codexApprovalPreset}
  disabled={snapshot.codexPermissionDisabled}
  onChoose={id=>bridge('approval',id,{provider:'codex',menuID:snapshot.popupID})}
  onLearnMore={()=>bridge('codexPermissionHelp','',{menuID:snapshot.popupID})}/>;
 const disabled=snapshot.busy||!snapshot.connected;
 const choose=value=>bridge('approval',value,{provider:'pi',menuID:snapshot.popupID});
 return <>
  <Menu.Header>{ui("模式")}</Menu.Header>
  <Menu.Item checked={!snapshot.planning&&snapshot.approvalMode==='smart'} checkedRole="radio" shortcut="1" disabled={disabled} description={ui("读取和搜索自动通过，其他工具先询问")} onClick={()=>choose('smart')}>{ui("自动")}</Menu.Item>
  <Menu.Item checked={!snapshot.planning&&snapshot.approvalMode==='manual'} checkedRole="radio" shortcut="2" disabled={disabled} description={ui("每次调用工具前询问")} onClick={()=>choose('manual')}>{ui("手动")}</Menu.Item>
  <Menu.Item checked={!!snapshot.planning} checkedRole="radio" shortcut="3" disabled={disabled} description={ui("只读分析，禁止命令和文件修改")} onClick={()=>choose('plan')}>{ui("计划")}</Menu.Item>
  <Menu.Item checked={!snapshot.planning&&snapshot.approvalMode==='off'} checkedRole="radio" disabled={disabled} description={ui('仅当前会话，工具执行前不再询问')} onClick={()=>choose('off')}>{ui("跳过审批")}</Menu.Item>
  {snapshot.approvalError&&<><Menu.Separator/><Menu.Header>{snapshot.approvalError}</Menu.Header><Menu.Item onClick={()=>bridge('reloadApproval','')}>{ui("重新读取")}</Menu.Item></>}
 </>;
}
function CustomMenuOption({item,reduced,onSelect}){
 const [engaged,setEngaged]=useState(false),avatar=item.avatar;
 if(avatar?.kind==='call-character'){
  const name=ui(item.title);
  return <Menu.Item role="menuitemradio" aria-checked={item.checked} label={name} aria-label={name} title={name} disabled={!item.enabled}
   data-menu-choice={item.id} data-recipient-kind={avatar.kind} onClick={onSelect}>
   <img className="menu-call-character-avatar" src={avatar.image} alt="" draggable={false}/>
  </Menu.Item>;
 }
 const providerIcon=item.symbol==='ProviderPlaude'?<span className="menu-provider-mark menu-provider-plaude"><Spark size={18} reduced={reduced}/></span>:item.symbol==='ProviderCodex'?<span className="menu-provider-mark menu-provider-codex" aria-hidden="true"><svg viewBox="0 0 24 24" focusable="false"><defs><linearGradient id="menu-codex-cloud" x1="0.22" y1="0.06" x2="0.72" y2="0.98"><stop offset="0%" stopColor="#A2ACFD"/><stop offset="48%" stopColor="#7C8CFA"/><stop offset="100%" stopColor="#4154F0"/></linearGradient></defs><g fill="url(#menu-codex-cloud)"><circle cx="11.3" cy="6.6" r="4.55"/><circle cx="15.9" cy="8.1" r="4.3"/><circle cx="18.0" cy="12.8" r="4.05"/><circle cx="14.3" cy="17.2" r="4.35"/><circle cx="8.9" cy="16.5" r="4.15"/><circle cx="5.9" cy="11.9" r="3.85"/><circle cx="7.9" cy="8.1" r="3.7"/><circle cx="12.0" cy="12.0" r="5.2"/></g><path className="codex-mark-prompt" d="M8.2 9.4 10.6 12.1 8.2 14.8"/><path className="codex-mark-cursor" d="M12.5 14.7h4.1"/></svg></span>:item.symbol==='ProviderAntigravity'?<span className="menu-provider-mark menu-provider-antigravity" aria-hidden="true"><svg viewBox="0 0 24 24" focusable="false"><defs><linearGradient id="menu-ag-arch" x1="0.1" y1="0.08" x2="0.92" y2="0.92"><stop offset="0%" stopColor="#EA4335"/><stop offset="28%" stopColor="#FBBC04"/><stop offset="56%" stopColor="#34A853"/><stop offset="82%" stopColor="#4285F4"/><stop offset="100%" stopColor="#7C3AED"/></linearGradient></defs><path fill="url(#menu-ag-arch)" d="M12 3c-2 0-3.2 2.2-4.5 6.6-1 3.4-2.2 6.2-3.9 8.4-.7 1-.3 2.6 1.1 2.6 1.6 0 3.1-1.8 4.5-4.4 1-1.8 1.8-2.8 2.8-2.8s1.8 1 2.8 2.8c1.4 2.6 2.9 4.4 4.5 4.4 1.4 0 1.8-1.6 1.1-2.6-1.7-2.2-2.9-5-3.9-8.4C15.2 5.2 14 3 12 3Z"/></svg></span>:null;
 return <Menu.Item icon={providerIcon||item.symbol||undefined} description={item.description?ui(item.description):undefined} checked={item.checked} checkedRole={item.checked===undefined?undefined:'radio'} disabled={!item.enabled} tone={item.destructive?'danger':undefined} shortcut={item.shortcut||undefined}
  data-menu-choice={item.id} data-recipient-kind={avatar?.kind} onPointerEnter={()=>setEngaged(true)} onPointerLeave={()=>setEngaged(false)} onFocus={()=>setEngaged(true)} onBlur={()=>setEngaged(false)} onClick={onSelect}>
  {avatar?<span className="menu-recipient-row"><span className="menu-recipient-portrait">{avatar.kind==='room'?<BotGroupAvatar members={avatar.members} expanded={engaged} reduced={reduced}/>:<BotAvatar shape={avatar.shape} hovered={engaged} reduced={reduced} enter={false} paused/>}</span><span className="menu-recipient-name" title={item.title}>{item.title}</span></span>:ui(item.title)}
 </Menu.Item>;
}
function CustomMenuContents({snapshot,onSelect}){
 return (snapshot.menuItems||[]).map(item=>item.heading?<Menu.Header key={item.id}><span data-menu-section={item.id}>{ui(item.title)}</span></Menu.Header>:item.separator?<Menu.Separator key={item.id}/>:<CustomMenuOption key={item.id} item={item} reduced={snapshot.reducedMotion} onSelect={()=>onSelect(item.id)}/>);
}
function Popup({snapshot}){
 const [open,setOpen]=useState(true),anchor=snapshot.anchor||{x:0,y:0,width:24,height:24};
 const pendingAction=useRef(),delivered=useRef(false);
 const afterClose=(...args)=>{pendingAction.current=args;setOpen(false);};
 const complete=value=>{if(value||delivered.current)return;delivered.current=true;if(pendingAction.current)bridge(...pendingAction.current);else bridge('close','',{menuID:snapshot.popupID});};
 const upper=snapshot.menuSide==='top'||['account','approval'].includes(snapshot.popup),illustrated=(snapshot.menuItems||[]).some(item=>item.avatar);
 const agPermissions=snapshot.popup==='approval'&&snapshot.antigravityMode;
 const codexPermissions=snapshot.popup==='approval'&&snapshot.codexMode;
 const menuWidth=agPermissions?(snapshot.locale==='zh-CN'?204:264):codexPermissions?'min(320px, calc(100vw - 16px))':snapshot.menuWidth||(snapshot.popup==='account'?272:snapshot.popup==='approval'?280:200);
 const label=snapshot.menuLabel||({row:'会话选项',account:'账户菜单',approval:'选择权限模式',navigation:'更多'})[snapshot.popup]||'筛选和分组最近对话';
 return <PopupActionContext.Provider value={afterClose}><div data-size="sm" data-menu-id={snapshot.popupID}><Menu.Root open={open} onOpenChange={setOpen} onOpenChangeComplete={complete}>
  <Menu.Trigger render={<button aria-label={label} style={{position:'absolute',left:anchor.x,top:anchor.y,width:anchor.width,height:anchor.height,opacity:0,pointerEvents:'none'}}/>}/>
  <Menu.Popup className={agPermissions?'ag-permissions-popup':codexPermissions?'codex-permissions-popup':undefined} side={upper?'top':'bottom'} align={upper&&!agPermissions?'start':'end'} sideOffset={agPermissions?6:4} style={{minWidth:menuWidth,...(illustrated?{width:snapshot.menuWidth||240,maxWidth:'calc(100vw - 24px)',maxHeight:'min(320px, var(--available-height, 320px))',overflowY:'auto'}:{})}} finalFocus={false}>
   {snapshot.popup==='custom'?<CustomMenuContents snapshot={snapshot} onSelect={id=>afterClose('customMenuAction',id,{menuID:snapshot.popupID})}/>:snapshot.popup==='account'?<AccountContents snapshot={snapshot}/>:snapshot.popup==='approval'?<ApprovalContents snapshot={snapshot}/>:snapshot.popup==='row'?<RowContents snapshot={snapshot}/>:snapshot.popup==='navigation'?<>{[['projects','项目','Projects'],['artifacts','产物','Artifacts'],['scheduled','定时任务','Clock']].map(([page,label,icon])=><Menu.Item key={page} icon={icon} onClick={()=>afterClose('navigate',page)}>{ui(label)}</Menu.Item>)}</>:<FilterContents snapshot={snapshot}/>}
  </Menu.Popup>
 </Menu.Root></div></PopupActionContext.Provider>;
}
function SessionRow({row,snapshot,renameRefs,disclosure}){
 const startEdit=useRef(null),menuOpen=snapshot.menuID===row.id;
 useEffect(()=>{renameRefs.current.set(row.id,startEdit);return()=>renameRefs.current.delete(row.id);},[row.id]);
 const mark=<span className="sidebar-history-mark" data-state={row.running?'running':row.awaiting?'awaiting':row.unread?'unread':'settled'}>{row.running?<StatusDot kind="running"/>:row.awaiting?<SidebarIcon name="Hand" size="sm" className="text-warning"/>:row.unread?<StatusDot kind="ready"/>:<SettledMark/>}</span>;
 return <SidebarRow variant="recent" selected={snapshot.selectedID===row.id} disabled={snapshot.disabled} leadingAction={disclosure} icon={disclosure?<span/>:<StatusAction action={{label:ui(row.unread?'标记为已读':'标记为未读'),onActivate:()=>bridge('rowAction','unread',{id:row.id})}}>{row.pinned?<SidebarIcon name="Pin" size="xs"/>:mark}</StatusAction>}
   menu={<RowMenuButton aria-label={row.title+' '+ui('更多选项')} aria-haspopup="menu" aria-expanded={menuOpen} onClick={event=>{bridge('popup','row',{id:row.id,anchor:anchorFor(event)});}}/>}
   menuOpen={snapshot.menuID===row.id&&menuOpen} onClick={()=>bridge('open',row.id)} startEditRef={startEdit} renameValue={row.title} renameMaxLength={200}
   onRename={row.type==='bot'?undefined:value=>new Promise((resolve,reject)=>{const token=crypto.randomUUID();window.__sidebarRenames??=new Map();window.__sidebarRenames.set(token,{resolve,reject});bridge('rename',value,{id:row.id,token});})} onContextMenu={event=>{event.preventDefault();popupTrigger=event.currentTarget;bridge('popup','row',{id:row.id,anchor:{x:event.clientX,y:event.clientY,width:1,height:1}});}} aria-label={row.title} data-session-id={row.id}>{row.title}</SidebarRow>;
}
function SessionBranch({row,snapshot,renameRefs}){
 const [expanded,setExpanded]=useState(true),children=row.children||[];
 useEffect(()=>{if(children.some(child=>child.id===snapshot.selectedID))setExpanded(true);},[snapshot.selectedID]);
 if(!children.length)return <SessionRow row={row} snapshot={snapshot} renameRefs={renameRefs}/>;
 const disclosure=<button className="sidebar-call-disclosure" aria-label={row.title+' '+ui('任务')} aria-expanded={expanded} disabled={snapshot.disabled} onClick={()=>setExpanded(!expanded)}><SidebarIcon name="CaretRight" size="xs"/></button>;
 return <div className="sidebar-call-branch" data-call-id={row.id}>
  <SessionRow row={row} snapshot={snapshot} renameRefs={renameRefs} disclosure={disclosure}/>
  {expanded&&<div className="sidebar-call-children" role="group" aria-label={row.title}>{children.map(child=><SessionRow key={child.id} row={child} snapshot={snapshot} renameRefs={renameRefs}/>)}</div>}
 </div>;
}
function NewConversationIcon(){
 // Use the navigation glyphs' shared ANIM axis for the SVG's small opening gesture.
 return <svg className="sidebar-new-icon" data-cds="Icon" data-cds-anim="" viewBox="0 0 20 20" fill="none" stroke="currentColor" strokeWidth="1.25" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
  <path className="sidebar-new-icon-body" d="M8.75 4.25h-3.5a2 2 0 0 0-2 2v6.5a2 2 0 0 0 2 2h1.5v2.5l3.5-2.5h4.5a2 2 0 0 0 2-2V10"/>
  <g className="sidebar-new-icon-plus"><path d="M11.25 5.75h6M14.25 2.75v6"/></g>
 </svg>;
}
function Sidebar({snapshot}){
 const renameRefs=useRef(new Map());
 useEffect(()=>{const handler=value=>{if(value.action==='rename')renameRefs.current.get(value.id)?.current?.();if(value.action==='renameResult'){const pending=window.__sidebarRenames?.get(value.token);if(pending){window.__sidebarRenames.delete(value.token);value.error?pending.reject(new Error(value.error)):pending.resolve();}}};command=handler;return()=>{if(command===handler)command=undefined;};},[]);
 useEffect(()=>{if(snapshot.command?.eventID){command?.(snapshot.command);bridge('commandHandled',snapshot.command.eventID);}},[snapshot.command?.eventID]);
 const codeProjects=snapshot.mode==='code'&&(snapshot.settings?.group||'project')==='project';
 const chatCategories=['none','type'].includes(snapshot.settings?.group||'none');
 const filtered=(snapshot.settings?.type||'all')!=='all'||(snapshot.settings?.status||'active')!=='active'||Number(snapshot.settings?.activity)>0;
 const groups=codeProjects?projectCodeSidebar(snapshot.sessions||[],snapshot.projects||[],snapshot.settings||{},snapshot.now||Date.now(),snapshot.locale):(chatCategories?projectChatSidebar:projectSidebar)(snapshot.sessions||[],snapshot.settings||{},snapshot.now||Date.now(),snapshot.locale);
 const [collapsed,setCollapsed]=useState({}),[hovered,setHovered]=useState(false);
 const nav=snapshot.mode==='code'?[['new','新建','Add'],['search','搜索','Search'],['customize','自定义','Tool']]:[['new','新建','Add'],['search','搜索','Search'],['projects','项目','Projects'],['artifacts','产物','Artifacts'],['scheduled','定时任务','Clock'],['customize','自定义','Tool']];
 const filter=<Button variant="ghost" size="xs" iconOnly icon={<SidebarIcon name="Filter" animated size="xs"/>} aria-label={ui("筛选和分组最近对话")} aria-haspopup="menu" aria-expanded={snapshot.menuID==='filter'} onClick={event=>bridge('popup','filter',{anchor:anchorFor(event)})}/>;
 const header=groupLabel({collapsed:!!collapsed.recents,onToggle:()=>setCollapsed({...collapsed,recents:!collapsed.recents}),trailing:<span className="sidebar-group-status"><span className="sidebar-loading-slot"><LoadingMark active={Boolean(!collapsed.recents&&!groups.length&&snapshot.loading)} label="正在载入会话…" variant="inline" reduced={snapshot.reducedMotion} provider={snapshot.mode==='code'?snapshot.codeProvider:'pi'}/></span><span className={'sidebar-header-actions '+(snapshot.menuID?'is-open':'')}><Button variant="ghost" size="xs" iconOnly icon={<SidebarIcon name="ArrowUpRight" animated size="xs"/>} aria-label={ui("查看全部对话和任务")} onClick={()=>bridge('navigate','sessions')}/>{filter}</span></span>},{label:ui('会话')});
 if(snapshot.mode==='duet')return null;
 if(snapshot.mode==='bot')return <BotNavigation snapshot={snapshot} bridge={bridge} Icon={SidebarIcon} Button={Button} MenuButton={RowMenuButton} onSettingsMenu={event=>bridge('popup','account',{anchor:anchorFor(event)})}/>;
 return <div className="dframe-root sidebar-host" data-variant="web"><div className="dframe-sidebar sidebar-content" data-density="compact" data-variant="desktop">
   <nav className="sidebar-navigation">
    {nav.map(([page,label,icon])=><SidebarRow key={page} data-navigation-action={page} selected={page===snapshot.page} disabled={page==='new'&&(snapshot.newDisabled??snapshot.disabled)} icon={page==='new'?<NewConversationIcon/>:<SidebarIcon name={icon} animated size="sm"/>} onClick={()=>bridge(page==='search'?'search':'navigate',page)}>{ui(label)}</SidebarRow>)}{snapshot.mode==='code'&&<SidebarRow icon={<SidebarIcon name="CaretRight" animated size="sm"/>} onClick={event=>bridge('popup','navigation',{anchor:anchorFor(event)})}>{ui("更多")}</SidebarRow>}</nav>
   <section className="sidebar-recents group/section" data-hover-within={hovered?'':undefined} onMouseEnter={()=>setHovered(true)} onMouseLeave={()=>setHovered(false)} aria-label={ui("最近对话和任务")}>
   <NavigationList header={header} scrollResetKey={JSON.stringify(snapshot.settings)}>
    {!collapsed.recents&&groups.map(group=>{
     if(codeProjects||group.icon){const expanded=group.project?(snapshot.projectExpansion?.[group.id]??group.id===(snapshot.activeProject||'')):!collapsed[group.id];return <React.Fragment key={group.id}>{group.project&&group===groups.find(item=>item.project)&&<div className="sidebar-project-add"><span>{ui('项目')}</span><Button variant="ghost" size="xs" iconOnly icon={<SidebarIcon name="Add" animated size="xs"/>} aria-label={ui('添加工作文件夹')} disabled={snapshot.busy} onClick={()=>bridge('addProject','')}/></div>}<section className="sidebar-session-group sidebar-project-group">
      <div className="sidebar-project-heading" data-sidebar-category={group.id}><SidebarRow icon={group.icon==='Bot'?<BotModeIcon/>:<SidebarIcon name={group.icon||(group.project?'Folder':'Chat')} animated size="sm"/>} aria-expanded={expanded} title={group.project?group.id:undefined} onClick={()=>group.project?bridge('projectExpansion',group.id,{expanded:!expanded}):setCollapsed({...collapsed,[group.id]:expanded})}>{group.labelKey?ui(group.labelKey):group.label}</SidebarRow><div className="sidebar-project-actions">
       {group.project&&<Button variant="ghost" size="xs" iconOnly icon={<SidebarIcon name="ArrowUpRight" size="xs"/>} aria-label={ui('在访达中打开项目')} onClick={()=>bridge('projectReveal',group.id)}/>}
       {group.project&&<Button variant="ghost" size="xs" iconOnly icon={<SidebarIcon name="Add" animated size="xs"/>} disabled={snapshot.newDisabled??snapshot.disabled} aria-label={ui('在此项目新建会话')} onClick={()=>bridge('projectNew',group.id)}/>}
      </div></div>
      {expanded&&<div className="sidebar-project-sessions">{group.rows.map(row=><SessionBranch key={row.id} row={row} snapshot={snapshot} renameRefs={renameRefs}/>)}{group.project&&!group.rows.length&&<span className="sidebar-project-empty">{ui('暂无会话')}</span>}</div>}
     </section></React.Fragment>;}
     return <section key={group.id} className="sidebar-session-group">{group.label&&groupLabel({onToggle:()=>setCollapsed({...collapsed,[group.id]:!collapsed[group.id]}),collapsed:!!collapsed[group.id],kind:'group'},{label:group.labelKey?ui(group.labelKey):group.label})}{!collapsed[group.id]&&group.rows.map(row=><SessionBranch key={row.id} row={row} snapshot={snapshot} renameRefs={renameRefs}/>)}</section>;
    })}
    {snapshot.mode==='code'&&(collapsed.recents||!groups.some(group=>group.project))&&<div className="sidebar-project-add"><span>{ui('项目')}</span><Button variant="ghost" size="xs" iconOnly icon={<SidebarIcon name="Add" animated size="xs"/>} aria-label={ui('添加工作文件夹')} disabled={snapshot.busy} onClick={()=>bridge('addProject','')}/></div>}
    {!collapsed.recents&&!groups.length&&!snapshot.loading&&filtered&&<div className="sidebar-empty">{ui('没有符合筛选条件的会话')}</div>}
    {snapshot.hasMore&&<Button variant="ghost" size="xs" onClick={()=>bridge('loadMore','')}>{ui("加载更多")}</Button>}
   </NavigationList>
   </section>
   <footer className="sidebar-footer">
    <Button variant="ghost" size="sm" className="sidebar-account-button" tooltip={false} aria-label={ui("账户菜单")} aria-haspopup="menu" aria-expanded={snapshot.menuID==='account'} onClick={event=>bridge('popup','account',{anchor:anchorFor(event)})}><img alt="" src="plaude-chat://reference/official-spark.svg"/><span className="sidebar-account-name">{ui('Plaude')}</span><SidebarIcon name="CaretDown" size="xs"/></Button>
    <SidebarMobileRemote Button={Button} snapshot={snapshot} anchorFor={anchorFor} onToggle={anchor=>bridge('mobileRemoteToggle','mobile-remote',{anchor,ownerProfile:snapshot.profile})}/>
   </footer>
 </div></div>;
}
function PiApprovalTrigger({snapshot,onClick}){
 const content=useRef(null);
 useLayoutEffect(()=>{
  const observer=new ResizeObserver(([entry])=>{
   bridge('approvalTriggerWidth','',{width:Math.ceil(entry.contentRect.width)});
  });
  observer.observe(content.current);
  return ()=>observer.disconnect();
 },[]);
 const label=snapshot.planning?'计划':({smart:'自动',manual:'手动',off:'跳过审批'})[snapshot.approvalMode]||'权限模式';
 const iconName=snapshot.planning?'Checklist':'Trust';
 return <div className="pi-approval-trigger" ref={content}>
  <Button variant="ghost" size="xs" tooltip={false} aria-label={ui("选择权限模式")} aria-haspopup="menu" aria-expanded={snapshot.menuID==='approval'} disabled={snapshot.busy} onClick={onClick}><span style={{display:'inline-flex',alignItems:'center',gap:5,whiteSpace:'nowrap'}}><SidebarIcon name={iconName} size="xs"/><span>{ui(label)}</span><SidebarIcon name="CaretDown" size="xs"/></span></Button>
 </div>;
}
function ApprovalTrigger({snapshot}){
 const onClick=event=>bridge('popup','approval',{anchor:anchorFor(event)});
 if(snapshot.antigravityMode)return <AntigravityPermissionsTrigger options={snapshot.antigravityPresets}
  selected={snapshot.antigravityPreset} defaultPreset={snapshot.antigravityDefaultPreset} open={snapshot.menuID==='approval'}
  disabled={snapshot.antigravityPermissionDisabled} onClick={onClick}/>;
 if(snapshot.codexMode)return <CodexPermissionsTrigger options={codexPolicies} selected={snapshot.codexApprovalPreset}
  open={snapshot.menuID==='approval'} disabled={snapshot.codexPermissionDisabled} onClick={onClick}/>;
 return <PiApprovalTrigger snapshot={snapshot} onClick={onClick}/>;
}
function SettingsNavigation({snapshot}){
 const groups=[['设置',[['general','常规','Settings','外观 主题 字体 文字大小 动效'],['usage','用量','Chart','Usage tokens 用量 输入 输出 每日 统计'],['code','Code','Code','工作文件夹 模型 provider Pi 权限']]],['此电脑',[['system','系统','Computer','版本 存储 本地 数据 连接 Pi version storage data connection'],['clawd','桌宠','Smiley','Clawd 螃蟹 桌面 陪伴 位置 大小 快捷对话 快捷键'],['cuet','Cuet','Voice','助手 唤醒词 麦克风 语音 音乐 划词 圈选 转写 动效 记忆 模型 权限 Mac Duet Apple Music']]],['自定义',[['skills','Skills','Scroll','技能 SKILL.md'],['connectors','连接器','Connectors','MCP 服务 配置']]]];
 const query=(snapshot.settingsQuery||'').toLocaleLowerCase();
 return <div className="dframe-root settings-navigation"><NavigationList>{groups.map(([label,items])=>{const rows=items.filter(row=>[...row,ui(row[1])].join(' ').toLocaleLowerCase().includes(query));return !!rows.length&&<section key={label}>{groupLabel({kind:'group'},{label:ui(label)})}{rows.map(([id,title,icon])=><SidebarRow key={id} selected={snapshot.settingsPage===id} icon={<span className="settings-nav-icon" data-settings-icon={icon}><Icon name={icon} animated size="sm"/></span>} onClick={()=>bridge('settingsPage',id)}>{ui(title)}</SidebarRow>)}</section>;})}</NavigationList></div>;
}
function App(){
 const [snapshot,setSnapshot]=useState(null);
 const latest=snapshot?.mode==='code'&&(snapshot.scene==='sidebar'||snapshot.scene==='popup'&&['row','filter','section','project'].includes(snapshot.popup));
 useLayoutEffect(()=>{update=setSnapshot;bridge('ready','');return()=>{update=undefined;};},[]);
 useLayoutEffect(()=>{if(!snapshot)return;const doc=document.documentElement;doc.dataset.mode=snapshot.dark?'dark':'light';doc.dataset.reduceMotion=snapshot.reducedMotion?'true':'false';doc.dataset.reducedMotion=snapshot.reducedMotion?'true':'false';doc.style.colorScheme=snapshot.dark?'dark':'light';},[snapshot?.dark,snapshot?.reducedMotion]);
 if(!snapshot)return null;
 if(snapshot.scene==='botRailPreview')return <BotRailPreview snapshot={snapshot} bridge={bridge}/>;
 if(snapshot.scene==='sidebar')return <div className="workspace-sidebar" data-workspace={snapshot.mode}><header className="workspace-sidebar-chrome">
    {snapshot.mode==='bot'&&<button type="button" className="duet-mode" data-navigation-action="duet" title="Duet" aria-label="Duet"
      disabled={snapshot.disabled||snapshot.duetDisabled}
      onClick={()=>bridge('mode','duet',{originMode:snapshot.mode,ownerProfile:snapshot.profile,origin:snapshot.selectedID,originRoom:snapshot.botRoomID})}>
      <DuetSidebarIcon/>
    </button>}
    <WorkspaceModeControl snapshot={snapshot} onChange={value=>bridge('mode',value)}/></header><WorkspaceSidebarTransition mode={snapshot.mode} reduced={snapshot.reducedMotion}>{latest?<DesktopCodeSidebar snapshot={snapshot} bridge={bridge} anchorFor={anchorFor} registerCommand={(value,previous)=>{if(value||command===previous)command=value;}}/>:<Sidebar snapshot={snapshot}/>}</WorkspaceSidebarTransition></div>;
 if(latest)return <DesktopCodePopup key={snapshot.popupID} snapshot={snapshot} bridge={bridge}/>;
 return snapshot.scene==='popup'?(snapshot.popup?<Popup key={snapshot.popupID} snapshot={snapshot}/>:null):snapshot.scene==='approvalTrigger'?<ApprovalTrigger snapshot={snapshot}/>:snapshot.scene==='accountDocument'?<AccountDocument snapshot={snapshot} bridge={bridge}/>:snapshot.scene==='settingsNavigation'?<SettingsNavigation snapshot={snapshot}/>:<Sidebar snapshot={snapshot}/>;
}
createRoot(document.getElementById('root')).render(<ReferenceLocale><App/></ReferenceLocale>);
