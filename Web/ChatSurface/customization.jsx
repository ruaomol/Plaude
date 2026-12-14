import React,{useEffect,useLayoutEffect,useRef,useState} from 'react';
import {Button,Icon,Menu,TextInput} from '@desktop/ui';
import {DirectoryCard} from '@desktop/directory-card';
import {DirectoryHeading} from '@desktop/directory';
import {CatalogArtwork} from './catalog-artwork.jsx';
import {CatalogFallbackIcon} from './catalog-icon.jsx';
import {DiscoverPromo} from '@desktop/discover-promo';
import {LibraryToolbar,LibrarySort,LibraryAdd} from '@desktop/library-toolbar';
import {DirectoryFilterTrigger} from '@desktop/directory-filter';
import {integrationStatusLabel,integrationCategoryLabel} from './customization-model.mjs';
import {IntegrationDirectory,IntegrationDetail} from './customization-integrations.jsx';
import {formatInterfaceMessage} from './localization.mjs';
const ui=(text,values)=>formatInterfaceMessage({defaultMessage:text},values);
const sources=[['all','全部'],['pi','Pi · npm']];
const skillKinds=[['all','全部'],['skill','技能'],['extension','扩展包'],['prompt','提示词模板'],['theme','主题']];
const tabs=[['Skills','Skills'],['连接器','连接器'],['插件','插件']];

// Native AppStore owns catalogue requests, revisions, mutations and trial receipts.
// This surface supplies only presentation state to the shipped directory controls.
export function Customization({snapshot:s,action}) {
 const discover=!!s.discover,skills=s.tab==='Skills',items=skills?(discover?s.skills:s.installedSkills):s.entries;
 const[searchOpen,setSearchOpen]=useState(!!s.query),[draft,setDraft]=useState(s.query||''),[browseAll,setBrowseAll]=useState(false);
 const composing=useRef(false),input=useRef(null),scope=useRef(s.sessionID),directory=useRef(null),scrolls=useRef(new Map());
 useLayoutEffect(()=>{if(!s.detail&&directory.current)directory.current.scrollTop=scrolls.current.get(s.sessionID)||0;},[s.sessionID,s.detail?.id]);
 useEffect(()=>{if(!composing.current&&document.activeElement!==input.current)setDraft(s.query||'');},[s.query]);
 useEffect(()=>{const next=s.sessionID;if(scope.current!==next){scope.current=next;setSearchOpen(!!s.query);setDraft(s.query||'');setBrowseAll(false);}},[s.sessionID]);
 useEffect(()=>{if(searchOpen)input.current?.focus();},[searchOpen]);
 const busy=!!s.busy||!!s.actionID||!!s.trialID;
 useLayoutEffect(()=>{if(directory.current) directory.current.scrollTop=0;},[s.page,s.query,s.sort,s.source]);
 const changeQuery=value=>{setDraft(value);if(!composing.current)action('query',value);};
 const open=entry=>action(skills?discover?'selectMarket':'selectSkill':'entryDetails',entry.id);
 const add=<fieldset className="customization-add" disabled={busy}><LibraryAdd showCreate showBrowse={false} addLabel={ui('添加')} addDisabled={busy} createItems={<>
  {skills?<><Menu.Item disabled={busy} icon="Add" onClick={()=>action('import','pi')}>{ui('从 Pi 添加')}</Menu.Item><Menu.Item disabled={busy} icon="Folder" onClick={()=>action('openFolder')}>{ui('打开 Skills 文件夹')}</Menu.Item>{!discover&&<><Menu.Separator/><Menu.Item disabled={busy} icon="ArrowClockwise" onClick={()=>action('updateAll')}>{ui('检查全部更新')}</Menu.Item></>}</>:<Menu.Item disabled={busy} icon="Add" onClick={()=>action('addEntry')}>{ui('添加'+s.tab)}</Menu.Item>}
 </>}/></fieldset>;
 const sortOptions=[{value:'relevance',label:ui('推荐')},{value:'name',label:ui('名称')}];
 const entryDiscovery=s.discovery||{};
 const filters=<Menu.Root><DirectoryFilterTrigger count={skills&&discover?(s.source&&s.source!=='all'?1:0)+(entryDiscovery.kind&&entryDiscovery.kind!=='all'?1:0):!skills?(entryDiscovery.source&&entryDiscovery.source!=='all'?1:0)+(entryDiscovery.category&&entryDiscovery.category!=='all'?1:0):!discover&&s.grouped?1:0}/><Menu.Popup align="end">
  {skills&&discover?<><Menu.GroupLabel>{ui('来源')}</Menu.GroupLabel>{sources.map(([id,label])=><Menu.Item key={id} checked={s.source===id} checkedRole="radio" onClick={()=>action('source',id)}>{ui(label)}</Menu.Item>)}<Menu.Separator/><Menu.GroupLabel>{ui('分类')}</Menu.GroupLabel>{skillKinds.map(([id,label])=><Menu.Item key={id} checked={(entryDiscovery.kind||'all')===id} checkedRole="radio" onClick={()=>action('skillKind',id)}>{ui(label)}</Menu.Item>)}<Menu.Separator/><Menu.Item icon="ArrowClockwise" onClick={()=>action('refresh')}>{ui('刷新')}</Menu.Item></>:skills?<><Menu.Item checked={!!s.grouped} onClick={()=>action('grouped',String(!s.grouped))}>{ui('按作者分组')}</Menu.Item><Menu.Item checked={!!s.newest} onClick={()=>action('newest')}>{ui('最新修改优先')}</Menu.Item></>:<><Menu.GroupLabel>{ui('来源')}</Menu.GroupLabel><Menu.Item checked={!entryDiscovery.source||entryDiscovery.source==='all'} checkedRole="radio" onClick={()=>action('entrySource','all')}>{ui('全部')}</Menu.Item>{(entryDiscovery.sources||[]).map(source=><Menu.Item key={source.id} checked={entryDiscovery.source===source.id} checkedRole="radio" onClick={()=>action('entrySource',source.id)}>{source.label}</Menu.Item>)}{(entryDiscovery.categories||[]).length>0&&<><Menu.Separator/><Menu.GroupLabel>{ui('分类')}</Menu.GroupLabel><Menu.Item checked={!entryDiscovery.category||entryDiscovery.category==='all'} checkedRole="radio" onClick={()=>action('entryCategory','all')}>{ui('全部')}</Menu.Item>{entryDiscovery.categories.map(category=><Menu.Item key={category.id} checked={entryDiscovery.category===category.id} checkedRole="radio" onClick={()=>action('entryCategory',category.id)}>{ui(integrationCategoryLabel(category.label||category.id))}</Menu.Item>)}</>}<Menu.Separator/><Menu.Item icon="ArrowClockwise" onClick={()=>action('refresh')}>{ui('刷新')}</Menu.Item></>}
 </Menu.Popup></Menu.Root>;
 const trial=entry=><Button size="sm" variant="secondary" icon="Chat" busy={s.trialID===entry.id} disabled={!s.canTrial||busy&&s.trialID!==entry.id} aria-label={ui('试用')+' '+entry.name} title={ui(entry.installed?'在新对话中试用':'添加并试用')} onClick={()=>action('trySkill',entry.id)}>{ui('试用')}</Button>;
 const install=entry=><Button iconOnly size="sm" variant="secondary" icon={entry.installed?'Check':'Add'} busy={s.actionID===entry.id&&s.trialID!==entry.id} disabled={entry.installed||entry.canInstall===false||busy} aria-label={ui(entry.installed?'已添加':'添加')+' '+entry.name} onClick={()=>action(skills?'install':'entryAdd',entry.id)}/>;
 const menu=entry=><Menu.Root><Menu.Trigger render={<Button iconOnly size="sm" variant="ghost" icon="DotsVertical" aria-label={entry.name+' '+ui('更多选项')}/>}/><Menu.Popup align="end">
  {skills?<><Menu.Item icon="Scroll" onClick={()=>open(entry)}>{ui('查看内容')}</Menu.Item><Menu.Item icon="Folder" onClick={()=>action('skillReveal',entry.id)}>{ui('在访达中显示')}</Menu.Item><Menu.Item icon="Copy" onClick={()=>action('skillCopy',entry.id)}>{ui('复制路径')}</Menu.Item>{entry.managed&&<><Menu.Separator/><Menu.Item icon="ArrowClockwise" disabled={busy} onClick={()=>action('skillUpdate',entry.id)}>{ui('检查更新')}</Menu.Item><Menu.Item variant="danger" disabled={busy} onClick={()=>action('skillRemove',entry.id)}>{ui('卸载…')}</Menu.Item></>}</>:<>
   <Menu.Item onClick={()=>action('entryDetails',entry.id)}>{ui('查看详情')}</Menu.Item>
   {s.tab==='连接器'&&<><Menu.Item disabled={busy} onClick={()=>action('entryTest',entry.id)}>{ui('测试连接')}</Menu.Item><Menu.Item disabled={busy||entry.canConfigure!==true} onClick={()=>action('entryConfigure',entry.id)}>{ui('配置工具')}</Menu.Item>{(entry.oauth||entry.authType==='oauth')&&<Menu.Item disabled={busy} onClick={()=>action('entryLogin',entry.id)}>{ui('登录或重新认证…')}</Menu.Item>}</>}
   <Menu.Item disabled={entry.canToggle===false||busy} onClick={()=>action('entryToggle',entry.id)}>{ui(entry.enabled?'停用':'启用')}</Menu.Item><Menu.Separator/><Menu.Item variant="danger" disabled={busy||entry.canRemove!==true} onClick={()=>action('entryRemove',entry.id)}>{ui('移除…')}</Menu.Item>
  </>}
 </Menu.Popup></Menu.Root>;
 const card=(entry,index)=> <div key={entry.id} className="customization-card" data-customization-card={entry.id}><DirectoryCard card="customize" chrome="card" kind={null}
  testId={'customization-card-'+index} icon={<span className="customization-skill-icon"><CatalogFallbackIcon entry={entry} kind="skill"/></span>}
  name={<button type="button" className="customization-card-name" onClick={()=>open(entry)}>{entry.name}</button>}
  description={entry.description} byline={[{kind:'text',text:entry.author||entry.provider||ui(entry.status||entry.source||'Pi')}]}
  control={discover?<div className="customization-card-actions">{skills&&entry.metadataOnly?<Button iconOnly size="sm" variant="secondary" icon="ArrowOutSquare" aria-label={ui('查看来源')+' '+entry.name} title={ui('查看来源')} onClick={()=>open(entry)}/>:<>{skills&&trial(entry)}{install(entry)}</>}</div>:<div className="customization-card-actions">{!skills&&<span className="text-footnote text-muted-as-secondary">{ui(integrationStatusLabel(entry.status))}</span>}{menu(entry)}</div>}/></div>;
 const list=items||[],home=!browseAll&&discover&&skills&&!s.query&&s.source==='all'&&(!entryDiscovery.kind||entryDiscovery.kind==='all')&&(s.page||1)===1;
 const featured=home&&(!entryDiscovery.kind||entryDiscovery.kind==='all')?(list.find(entry=>entry.source==='official'&&!entry.metadataOnly)||list.find(entry=>!entry.metadataOnly)):null;
 const heading=skills?discover?s.query?'搜索结果':'探索 Skills':'Skills':discover?'发现'+s.tab:'我的'+s.tab;
 const groups=!discover&&skills&&s.grouped?[...new Set(list.map(entry=>entry.author))].map(author=>({title:author,items:list.filter(entry=>entry.author===author)})):[{title:ui(heading),items:list}];
 return <main className="customization-root" data-customization-root data-tab={s.tab} data-discover={discover}>
  <div className="customization-page" ref={directory} onScroll={event=>{if(!s.detail)scrolls.current.set(s.sessionID,event.currentTarget.scrollTop);}} hidden={!!s.detail} inert={s.detail?true:undefined}>
   <h1 className="customization-title cds-reset font-voice text-2xl font-medium text-primary">{ui('自定义')}</h1>
   <div className="customization-toolbar">
    <nav className="customization-tabs" aria-label={ui('自定义分类')}>{tabs.map(([value,label])=><Button key={value} variant={s.tab===value?'secondary':'ghost'} size="lg" aria-current={s.tab===value?'page':undefined} onClick={()=>action('tab',value)}>{value==='Skills'?'Skills':ui(label)}</Button>)}</nav>
    <span className="customization-toolbar-divider" aria-hidden="true"/>
    <div className="customization-toolbar-body"><LibraryToolbar ariaLabel={ui('自定义范围')} tab={discover?'shared':'mine'} searching={!!s.query} onTabChange={value=>action('scope',value==='shared'?'discover':'mine')} controls={<div className="customization-toolbar-actions">
     <Button iconOnly variant="ghost" size="base" icon="Search" aria-label={ui('搜索')} aria-expanded={searchOpen} onClick={()=>setSearchOpen(!searchOpen)}/>
     {filters}
     {discover?<LibrarySort value={skills?s.sort||'relevance':entryDiscovery.sort||'relevance'} options={sortOptions} onChange={value=>action(skills?'sort':'entrySort',value)}/>:<Button iconOnly variant="ghost" size="base" icon="ArrowClockwise" aria-label={ui('刷新')} busy={s.refreshing} onClick={()=>action('refresh')}/>}
     {add}
    </div>}/></div>
   </div>
   {searchOpen&&<div className="customization-search"><TextInput ref={input} placeholder={ui(skills?'搜索 Pi 技能':'搜索')} aria-label={ui('搜索')} value={draft} onCompositionStart={()=>{composing.current=true;}} onCompositionEnd={event=>{composing.current=false;changeQuery(event.currentTarget.value);}} onChange={event=>changeQuery(event.target.value)} onKeyDown={event=>{if(event.key==='Escape'&&!composing.current){changeQuery('');setSearchOpen(false);}}}/>{draft&&<Button iconOnly icon="X" variant="ghost" size="sm" aria-label={ui('清除搜索')} onClick={()=>changeQuery('')}/>}</div>}
   <div className="customization-content" aria-busy={s.loading||undefined}>
    {(s.error||s.trialError)&&<div role="alert" className="customization-error"><Icon name="WarningCircle" size="sm"/><span>{s.trialError||s.error}</span><Button variant="secondary" size="sm" onClick={()=>s.trialError&&s.trialRetryID?action('trySkill',s.trialRetryID):action('refresh')}>{ui('重试')}</Button></div>}
    {s.notice&&<p role="status" className="text-footnote text-muted-as-secondary">{s.notice}</p>}
    {browseAll&&<div><Button variant="ghost" size="sm" icon="ArrowLeft" onClick={()=>setBrowseAll(false)}>{ui('发现')}</Button></div>}
    {skills?<>{featured&&<div data-customization-section="featured"><DiscoverPromo section="skills" position={0} block={{kind:'promo',key:featured.id,size:'large',label:featured.provider||'Pi',headline:featured.name,body:featured.description,art:<CatalogArtwork kind="skills" dark={s.dark} reduced={s.reducedMotion} suspended={!!s.detail}/>,items:[featured]}} pending={{pluginIds:new Set(),skillIds:new Set(),tryingKey:null}} deps={{overlay:{},analytics:{trackBlockViewed:()=>{},trackSeeAllClicked:()=>{},trackAddClicked:()=>{},trackItemClicked:()=>{},addContext:()=>({})},nativeControl:<Button variant="primary" disabled={busy||!!featured.installed} busy={s.actionID===featured.id} onClick={()=>action('install',featured.id)}>{ui(featured.installed?'已添加':'添加')}</Button>}} onSeeAll={()=>setBrowseAll(true)}/></div>}
    {s.loading&&list.length===0?<section data-customization-section="loading" aria-label={ui('正在加载')}><div className="customization-skeleton-heading"/><div className="customization-grid">{Array.from({length:6},(_,i)=><div key={i} className="customization-loading-card"><span/><div><span/><span/><span/></div></div>)}</div></section>:s.error&&!list.length?null:groups.map(group=><section key={group.title} data-customization-section={group.title} className="customization-section"><DirectoryHeading title={group.title} customize count={s.query?list.length:undefined} showAll={home&&s.pages>1?{href:'#',onOpen:()=>{setBrowseAll(true);}}:undefined}/>{group.items.length?<div className="customization-grid">{group.items.map(card)}</div>:<div className="customization-empty"><Icon name={s.query?'Search':'Scroll'} size="xl"/><h2 className="text-heading-semibold">{ui(s.query?'没有找到匹配的项目':discover?'这个来源暂时没有可用项目':skills?'添加您的第一个 Skill':'添加您的第一个'+s.tab)}</h2><p className="text-body text-muted-as-secondary">{ui(discover?'试试其他关键词或来源。':skills?'Skills 让 Pi 了解您的工作方式。':'为 Pi 连接您的工具与数据。')}</p><Button variant="secondary" onClick={()=>discover?changeQuery(''):action('scope','discover')}>{ui(discover?'清除搜索':'发现')}</Button></div>}</section>)}
    </>:<IntegrationDirectory snapshot={s} action={action} control={entry=>discover?install(entry):<div className="customization-card-actions"><span className="text-footnote text-muted-as-secondary">{ui(integrationStatusLabel(entry.status))}</span>{menu(entry)}</div>}/>}
    {discover&&s.pages>1&&<nav className="customization-pagination" aria-label={ui('分页')}><span className="text-footnote text-muted-as-secondary">{s.discovery?.cursorBased ? s.page : [s.total,' · ',s.page,' / ',s.pages]}</span><Button variant="ghost" size="sm" disabled={s.loading||s.page<=1} onClick={()=>action('page',String(s.page-1))}>{ui('上一页')}</Button><Button variant="ghost" size="sm" disabled={s.loading||s.page>=s.pages} onClick={()=>action('page',String(s.page+1))}>{ui('下一页')}</Button><Button iconOnly variant="ghost" size="sm" icon="ArrowClockwise" busy={s.refreshing} aria-label={ui('刷新技能市场')} onClick={()=>action('refresh')}/></nav>}
   </div>
  </div>
  <IntegrationDetail snapshot={s} action={action} control={entry=>entry.installed?menu(entry):install(entry)}/>
 </main>;
}
