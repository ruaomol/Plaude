import React,{useEffect,useLayoutEffect,useRef,useState,createContext,useContext} from 'react';
import {Provider,Button,Icon,Menu} from '@desktop/ui';
import {SidebarRow,GroupLabel,NavigationList,RowMenuButton} from '@desktop/sidebar';
import {CodeSectionCopy} from '@desktop/section-copy';
import {DesktopCopyContext} from './desktop-host.jsx';
import {formatInterfaceMessage,ui} from './localization.mjs';
import {projectCodeSections} from './sidebar-model.mjs';
import {SidebarMobileRemote} from './sidebar-mobile-remote.jsx';
import {SettledMark,StatusDot} from '@reference/sidebar-rows';
import {BotModeIcon} from './workspace-navigation.jsx';
const NavigationIcon=props=><Icon {...props} animated={false} aria-hidden="true"/>;
const SidebarHost=createContext(null);
const t=(text,values)=>formatInterfaceMessage({defaultMessage:text},values);
export function useDesktopSidebarStyle(enabled){useLayoutEffect(()=>{if(!enabled)return;const link=document.createElement('link');link.rel='stylesheet';link.href=new URL('desktop-sidebar.css',document.baseURI).href;link.dataset.desktopSidebar='5.11492.5';document.head.append(link);return()=>link.remove();},[enabled]);}
function DesktopProvider({snapshot,children}){return <DesktopCopyContext.Provider value={CodeSectionCopy}><Provider className="desktop-sidebar-root" mode={snapshot.dark?'dark':'light'} locale={snapshot.locale} platform="desktop" font="anthropic" density="comfortable">{children}</Provider></DesktopCopyContext.Provider>;}
export function DesktopCodeSidebar({snapshot,bridge,anchorFor,registerCommand}) {
 useDesktopSidebarStyle(true);
 const [collapsed,setCollapsed]=useState({}),renameRefs=useRef(new Map()),sectionRefs=useRef(new Map()),pending=useRef(new Map());
 const send=(action,value='',extra={})=>bridge(action,value,{ownerProfile:snapshot.profile,...extra});
 useEffect(()=>{const handler=value=>{if(value.action==='rename')renameRefs.current.get(value.id)?.current?.();if(value.action==='renameSection')sectionRefs.current.get(value.id)?.current?.();if(value.action==='renameResult'){const job=pending.current.get(value.token);if(job){pending.current.delete(value.token);value.error?job.reject(new Error(value.error)):job.resolve();}}};registerCommand(handler);return()=>{registerCommand(undefined,handler);for(const job of pending.current.values())job.reject(new Error('Sidebar closed'));pending.current.clear();};},[]);
 useEffect(()=>{if(snapshot.command?.eventID){if(snapshot.command.action==='rename')renameRefs.current.get(snapshot.command.id)?.current?.();if(snapshot.command.action==='renameSection')sectionRefs.current.get(snapshot.command.id)?.current?.();send('commandHandled',snapshot.command.eventID);}},[snapshot.command?.eventID]);
 const rename=(action,id,name)=>new Promise((resolve,reject)=>{const token=crypto.randomUUID();pending.current.set(token,{resolve,reject});send(action,name,{id,token});});
 const groups=projectCodeSections(snapshot.sessions||[],snapshot.projects||[],snapshot.settings||{},snapshot.now||Date.now(),snapshot.locale,snapshot.sections||[]);
 const popup=(kind,event,id)=>send('popup',kind,{id,anchor:anchorFor(event)});
 return <SidebarHost.Provider value={{snapshot,send,popup,rename,renameRefs,sectionRefs,collapsed,setCollapsed}}><DesktopProvider snapshot={snapshot}><div className="dframe-root desktop-code-sidebar" data-variant="desktop"><nav className="desktop-code-nav" aria-label={ui('导航')}>
  <SidebarRow data-navigation-action="new" disabled={snapshot.newDisabled??snapshot.disabled} icon={<NavigationIcon name="Add" size="sm"/>} selected={snapshot.page==='new'} onClick={()=>send('navigate','new')}>{ui('新建')}</SidebarRow>
  <SidebarRow icon={<NavigationIcon name="Search" size="sm"/>} onClick={()=>send('search')}>{ui('搜索')}</SidebarRow>
  <SidebarRow icon={<NavigationIcon name="Sliders" size="sm"/>} selected={snapshot.page==='customize'} onClick={()=>send('navigate','customize')}>{ui('自定义')}</SidebarRow>
  <SidebarRow icon={<NavigationIcon name="DotsHorizontal" size="sm"/>} onClick={event=>popup('navigation',event)}>{ui('更多')}</SidebarRow>
 </nav><NavigationList>{groups.map(group=><Group key={group.id} group={group}/>)}<Button variant="ghost" size="sm" icon={<NavigationIcon name="Add" size="sm"/>} onClick={()=>send('sectionCreate')}>{t('New section')}</Button>{snapshot.hasMore&&<Button variant="ghost" size="sm" onClick={()=>send('loadMore')}>{ui('加载更多')}</Button>}</NavigationList>
  <footer className="sidebar-footer desktop-code-footer">
   <Button className="desktop-code-account-button" variant="ghost" size="sm" icon={<NavigationIcon name="Settings" size="sm"/>} onClick={event=>popup('account',event)}>{ui('Plaude')}</Button>
   <SidebarMobileRemote Button={Button} snapshot={snapshot} anchorFor={anchorFor} onToggle={anchor=>send('mobileRemoteToggle','mobile-remote',{anchor})}/>
  </footer>
 </div></DesktopProvider></SidebarHost.Provider>;
}
function containsSession(row,id){return row.id===id||(row.children||[]).some(child=>containsSession(child,id));}
function HistoryMark({row}) {
  const state=row.awaiting?'awaiting':row.running?'running':row.unread?'unread':'settled';
  return <span className="sidebar-history-mark desktop-history-mark" data-state={state}>
    {row.awaiting?<NavigationIcon name="Hand" size="sm" className="text-warning"/>:row.running?<StatusDot kind="running"/>:row.unread?<StatusDot kind="ready"/>:<SettledMark/>}
  </span>;
}
function Session({row,child=false}) {
  const {snapshot,send,popup,rename,renameRefs}=useContext(SidebarHost);
  const startEdit=useRef(null),[childrenOpen,setChildrenOpen]=useState(true),children=row.children||[];
  useEffect(()=>{renameRefs.current.set(row.id,startEdit);return()=>renameRefs.current.delete(row.id);},[row.id]);
  const descendantSelected=children.some(child=>containsSession(child,snapshot.selectedID)),childrenID='code-children-'+encodeURIComponent(row.id);
  useEffect(()=>{if(descendantSelected)setChildrenOpen(true);},[snapshot.selectedID,descendantSelected]);
  const disclosure=children.length?<Button className="desktop-history-disclosure" variant="ghost" size="xs" iconOnly aria-label={row.title+' '+ui('任务')} aria-expanded={childrenOpen} aria-controls={childrenID} onClick={event=>{event.stopPropagation();setChildrenOpen(!childrenOpen);}} icon={<NavigationIcon name={childrenOpen?'CaretDown':'CaretRight'} size="xs"/>}/>:undefined;
  return <div className={child?'desktop-code-child':''}><SidebarRow variant="session" className="desktop-history-row" selected={snapshot.selectedID===row.id}
    icon={<HistoryMark row={row}/>} nameSuffix={row.pinned?<span className="desktop-history-pin"><NavigationIcon name="Pin" size="xs"/></span>:undefined}
    tail={children.length?<span className="desktop-code-child-count">{children.length}</span>:undefined} tailBesideControls={!!children.length}
    trailingAction={disclosure} trailingActionAtRest={!!children.length}
    menu={<RowMenuButton className="desktop-history-menu" aria-label={row.title+' '+ui('更多选项')} onClick={event=>popup('row',event,row.id)}/>} menuOpen={snapshot.menuID===row.id} disabled={snapshot.disabled} startEditRef={startEdit} renameValue={row.title} renameMaxLength={200} onRename={row.type==='bot'?undefined:name=>rename('rename',row.id,name)} onClick={event=>send(event.altKey&&row.type==='code'?'openSplit':'open',row.id)} onContextMenu={event=>{event.preventDefault();send('popup','row',{id:row.id,anchor:{x:event.clientX,y:event.clientY,width:1,height:1}});}} draggable={row.type==='code'&&!row.callParentID} onDragStart={event=>{event.dataTransfer.setData('application/x-plaude-session',row.id);event.dataTransfer.effectAllowed='move';}} data-session-id={row.id} aria-label={row.title}>{row.title}</SidebarRow>
    {!!children.length&&childrenOpen&&<div className="desktop-code-children" id={childrenID} role="group" aria-label={row.title+' '+ui('任务')}>{children.map(child=><Session key={child.id} row={child} child/>)}</div>}
  </div>;
 }
function Group({group}) {
  const {snapshot,send,popup,rename,sectionRefs,collapsed,setCollapsed}=useContext(SidebarHost);
  const startEdit=useRef(null),expanded=group.project?snapshot.projectExpansion?.[group.id]!==false:!collapsed[group.id];
  useEffect(()=>{if(group.section)sectionRefs.current.set(group.section,startEdit);return()=>{if(group.section)sectionRefs.current.delete(group.section);};},[group.section]);
  const toggle=()=>group.project?send('projectExpansion',group.id,{expanded:!expanded}):setCollapsed(previous=>({...previous,[group.id]:!previous[group.id]}));
  const trailing=<span className="desktop-code-group-actions">{group.project&&<Button iconOnly variant="ghost" size="xs" icon={<NavigationIcon name="Add" size="xs"/>} aria-label={ui('在此项目新建会话')} onClick={()=>send('projectNew',group.id)}/>}<RowMenuButton aria-label={t('Group and sort')} onClick={event=>popup(group.section?'section':group.project?'project':'filter',event,group.section||group.id)}/></span>;
  const icon=group.icon==='Bot'?<BotModeIcon/>:<NavigationIcon name={group.project?'Folder':group.section?'Collection':group.icon||'Code'} size="sm"/>;
  return <section className="desktop-code-history-group" data-sidebar-category={group.id} data-section-name={group.section} onDragOver={event=>{if(group.section&&event.dataTransfer.types.includes('application/x-plaude-session')){event.preventDefault();event.dataTransfer.dropEffect='move';}}} onDrop={event=>{if(!group.section)return;const id=event.dataTransfer.getData('application/x-plaude-session');if(id){event.preventDefault();send('sectionAssign',group.section,{id});}}}><GroupLabel className="desktop-code-group-heading" kind="group" leading={<span className="desktop-code-group-icon">{icon}</span>} badge={group.rows.length||undefined} collapsed={!expanded} onToggle={toggle} trailing={trailing} startRenameRef={startEdit} renameValue={group.label} onRename={group.section?name=>rename('sectionRename',group.section,name):undefined} renameOnDoubleClick={!!group.section}>{group.labelKey?ui(group.labelKey):group.label}</GroupLabel>{expanded&&group.rows.map(row=><Session key={row.id} row={row}/>)}{expanded&&group.section&&!group.rows.length&&<p className="desktop-code-empty">{t('Nothing here yet')}</p>}</section>;
 }


export function DesktopCodePopup({snapshot,bridge}) {
 useDesktopSidebarStyle(true);
 const[open,setOpen]=useState(true),pending=useRef(),delivered=useRef(false),anchor=snapshot.anchor||{x:0,y:0,width:24,height:24};
 const send=(action,value='',extra={})=>{pending.current=[action,value,{ownerProfile:snapshot.profile,...extra}];setOpen(false);};
 const complete=value=>{if(value||delivered.current)return;delivered.current=true;pending.current?bridge(...pending.current):bridge('close','',{menuID:snapshot.popupID});};
 const submenu=(label,options,value,key)=><Menu.Submenu><Menu.SubmenuTrigger>{label}</Menu.SubmenuTrigger><Menu.Popup side="right" align="start">{options.map(([id,label])=><Menu.Item key={id} checked={String(value)===id} indicator="radio" onClick={()=>send('filter',id,{key})}>{label}</Menu.Item>)}</Menu.Popup></Menu.Submenu>;
 const row=snapshot.row||{},section=snapshot.sectionName;
 return <DesktopProvider snapshot={snapshot}><Menu.Root open={open} onOpenChange={setOpen} onOpenChangeComplete={complete}><Menu.Trigger render={<button aria-label={ui('会话选项')} style={{position:'absolute',left:anchor.x,top:anchor.y,width:anchor.width,height:anchor.height,opacity:0,pointerEvents:'none'}}/>}/><Menu.Popup align="end" side="bottom" finalFocus={false}>
 {snapshot.popup==='project'?<><Menu.Item icon="Add" onClick={()=>send('projectNew',snapshot.projectPath)}>{ui('在此项目新建会话')}</Menu.Item><Menu.Item icon="Folder" onClick={()=>send('projectReveal',snapshot.projectPath)}>{ui('在访达中显示')}</Menu.Item><Menu.Separator/><Menu.Item icon="X" onClick={()=>send('projectRemove',snapshot.projectPath)}>{ui('从侧栏移除项目分区')}</Menu.Item><Menu.Item onClick={()=>send('addProject')}>{ui('添加项目文件夹')}</Menu.Item></>:snapshot.popup==='section'?<><Menu.Item onClick={()=>send('sectionNew',section)}>{t('New session')}</Menu.Item><Menu.Item onClick={()=>send('sectionCreate')}>{t('New section')}</Menu.Item><Menu.Separator/><Menu.Item onClick={()=>send('sectionRenameStart',section)}>{t('Rename section')}</Menu.Item><Menu.Item onClick={()=>send('sectionMove',section,{delta:-1})}>{ui('上移')}</Menu.Item><Menu.Item onClick={()=>send('sectionMove',section,{delta:1})}>{ui('下移')}</Menu.Item><Menu.Separator/><Menu.Item variant="danger" onClick={()=>send('sectionRemove',section)}>{t('Delete section')}</Menu.Item></>:snapshot.popup==='row'&&row.type==='bot'?<Menu.Item onClick={()=>send('rowAction','unread',{id:row.id})}>{ui(row.unread?'标记为已读':'标记为未读')}</Menu.Item>:snapshot.popup==='row'?<>
  {row.type==='code'&&!row.callParentID&&<Menu.Item onClick={()=>send('openSplit',row.id)}>{t('Open in split view')}</Menu.Item>}
  {row.type==='code'&&!row.callParentID&&<Menu.Submenu><Menu.SubmenuTrigger icon="Folder" disabled={row.running||row.awaiting}>{ui('移到项目')}</Menu.SubmenuTrigger><Menu.Popup side="right" align="start"><Menu.Item checked={!row.project} onClick={()=>send('moveProject','',{id:row.id})}>Code</Menu.Item>{(snapshot.projects||[]).map(project=><Menu.Item key={project.path} checked={row.project===project.path} onClick={()=>send('moveProject',project.path,{id:row.id})}>{project.name}</Menu.Item>)}</Menu.Popup></Menu.Submenu>}
  <Menu.Item onClick={()=>send('rowAction',row.opened?'workspaceRemove':'workspace',{id:row.id})}>{ui(row.opened?'从顶栏移出':'在顶栏打开')}</Menu.Item><Menu.Separator/>
  <Menu.Item icon="Pin" onClick={()=>send('rowAction','pin',{id:row.id})}>{ui(row.pinned?'取消置顶':'置顶')}</Menu.Item><Menu.Item onClick={()=>send('rowAction','unread',{id:row.id})}>{ui(row.unread?'标记为已读':'标记为未读')}</Menu.Item><Menu.Item onClick={()=>send('rowAction','rename',{id:row.id})}>{ui('重命名')}</Menu.Item>
  {row.type==='code'&&!row.callParentID&&<Menu.Submenu><Menu.SubmenuTrigger>{t('Move to section')}</Menu.SubmenuTrigger><Menu.Popup side="right" align="start"><Menu.Item checked={!row.group} onClick={()=>send('sectionAssign','',{id:row.id})}>{ui('未分组')}</Menu.Item>{snapshot.sections?.map(name=><Menu.Item key={name} checked={row.group===name} onClick={()=>send('sectionAssign',name,{id:row.id})}>{name}</Menu.Item>)}<Menu.Separator/><Menu.Item onClick={()=>send('sectionCreate','',{id:row.id})}>{t('New section')}</Menu.Item></Menu.Popup></Menu.Submenu>}
  <Menu.Separator/><Menu.Item onClick={()=>send('rowAction','archive',{id:row.id})}>{ui(row.archived?'取消归档':'归档')}</Menu.Item><Menu.Item variant="danger" onClick={()=>send('rowAction','delete',{id:row.id})}>{ui('删除')}</Menu.Item>
 </>:<>{submenu(t('Group by'),[['project',ui('项目')],['date',ui('日期')],['type',ui('类型')],['none',ui('无')]],snapshot.settings?.group||'project','group')}{submenu(t('Sort by'),[['recency',ui('最近活动')],['created',ui('创建日期')],['alpha',ui('名称')]],snapshot.settings?.sort||'recency','sort')}{submenu(ui('状态'),[['active',ui('未归档')],['archived',ui('已归档')],['all',ui('全部')]],snapshot.settings?.status||'active','status')}<Menu.Separator/><Menu.Item onClick={()=>send('sectionCreate')}>{t('New section')}</Menu.Item><Menu.Separator/><Menu.Item onClick={()=>send('filter','reset',{key:'reset'})}>{t('Reset to defaults')}</Menu.Item><Menu.Item onClick={()=>send('navigate','sessions')}>{ui('查看全部对话和任务')}</Menu.Item></>}
 </Menu.Popup></Menu.Root></DesktopProvider>;
}
