import React,{useEffect,useRef,useState} from 'react';
import {Button,Icon,Menu,Dialog} from '@desktop/ui';
import {ArtifactNewButton,ArtifactGallery} from '@desktop/artifacts';
import {ArtifactEmptyState} from '@desktop/artifact-empty';
import {Tabs} from '@desktop/sidebar';
import {ArtifactCategories} from './artifact-categories.jsx';
import {formatInterfaceMessage} from './localization.mjs';
import {creativeText,filterCreative} from './creative-model.mjs';
import {CreativeGallery} from './creative-gallery.jsx';
import {CreativePlayer} from './creative-player.jsx';
import {CreativeHero} from './creative-hero.jsx';
import {PromptGallery,PromptFilters} from './prompt-gallery.jsx';
import {filterPrompts} from './prompt-model.mjs';
const ui=(text,values)=>formatInterfaceMessage({defaultMessage:text},values);

export function Artifacts({snapshot,action}){
 // Older desktop snapshots include both packs. Reset filters, dialogs and
 // transient requests together if a host switches editions on the same page.
 const inspiration=snapshot.inspirationAvailable!==false;
 return <ArtifactPage key={inspiration?'full':'files'} inspiration={inspiration} snapshot={snapshot} action={action}/>;
}

function ArtifactPage({snapshot,action,inspiration}){
 const library=(inspiration&&snapshot.creativeLibrary)||{},entries=library.entries||[],locale=snapshot.locale;
 const promptLibrary=(inspiration&&snapshot.promptLibrary)||{},prompts=promptLibrary.entries||[];
 const[tab,setTab]=useState('files');
 const[promptTag,setPromptTag]=useState('all');
 const[query,setQuery]=useState(''),[layout,setLayout]=useState('grid'),[kind,setKind]=useState('all'),[family,setFamily]=useState('all'),[category,setCategory]=useState('all'),[selected,setSelected]=useState(null),[request,setRequest]=useState(null);
 const sent=useRef(false);
 const templates=tab==='templates',imagePrompts=tab==='prompts',selection=entries.find(e=>e.id===selected);
 useEffect(()=>{setSelected(null);setRequest(null);sent.current=false;},[library.revision]);
 useEffect(()=>{const receipt=snapshot.creativeRequest;if(receipt&&request&&receipt.requestID===request.requestID&&receipt.status==='failed'&&request.pending){sent.current=false;setRequest(previous=>({...previous,pending:false}));}},[snapshot.creativeRequest,request]);

 const useEntry=entry=>{if(sent.current||snapshot.busy)return;const requestID=crypto.randomUUID();sent.current=true;setRequest({requestID,id:entry.id,pending:true});action('creativeUse',{id:entry.id,revision:library.revision,requestID});};
 const changeTab=value=>{setTab(value);setQuery('');setKind('all');setSelected(null);};
 const filtered=filterCreative(entries,{query,family,category});
 const filteredPrompts=filterPrompts(prompts,{query,tag:promptTag});
 const promptListing=imagePrompts&&<PromptGallery edits={snapshot.imagePromptEdits||{}} entries={filteredPrompts} revision={promptLibrary.revision} layout={layout} locale={locale} dark={snapshot.dark} reduced={snapshot.reducedMotion} busy={snapshot.busy} receipt={snapshot.creativeRequest} action={action}/>;
 const items=imagePrompts?filteredPrompts.map(entry=>({key:entry.id,title:entry.title})):templates?filtered.map(entry=>({key:entry.id,title:creativeText(entry.title,locale)})):(snapshot.files||[]).filter(file=>(kind==='all'||file.category===kind)&&(!query||file.title.toLocaleLowerCase().includes(query.toLocaleLowerCase()))).map(file=>({
  key:file.id,title:file.title,source:'chat',typeSlug:file.typeSlug,typeTitle:file.kind,note:file.size,
  nativeCover:<div className="desktop-artifact-thumbnail">{file.thumbnail?<img src={file.thumbnail} alt=""/>:<Icon name={file.icon||'File'} size="xl"/>}</div>,
  nativeMenu:()=><Menu.Root><Menu.Trigger render={<Button iconOnly variant="ghost" size="sm" icon="DotsVertical" aria-label={file.title}/>}/><Menu.Popup align="end"><Menu.Item icon="Pin" onClick={()=>action('artifactPin',{id:file.id,revision:file.revision})}>{ui(file.pinned?'Unpin':'Pin')}</Menu.Item><Menu.Item icon="Folder" onClick={()=>action('artifactReveal',{id:file.id,revision:file.revision})}>{ui('Show in Finder')}</Menu.Item><Menu.Separator/><Menu.Item variant="danger" onClick={()=>action('artifactTrash',{id:file.id,revision:file.revision})}>{ui('Move to Trash…')}</Menu.Item></Menu.Popup></Menu.Root>,
  updatedAtMs:file.updatedAt,createdAtMs:file.updatedAt,sortAtMs:file.updatedAt,nativeIcon:file.icon,nativeThumbnail:file.thumbnail,
  onNavigate:()=>action('artifactOpen',{id:file.id,revision:file.revision}),onToggleStar:()=>action('artifactPin',{id:file.id,revision:file.revision}),starred:file.pinned,
 }));
 const categories=[...new Map(entries.filter(e=>family==='all'||e.family===family).map(e=>[e.category,{id:e.category,title:creativeText(e.categoryTitle,locale)}])).values()];
 const filters=templates?categories:(snapshot.artifactKinds||[]);
 const creationCategories=<section className="artifact-category-section"><p>{ui('创建新内容')}</p><ArtifactCategories kinds={snapshot.artifactKinds} busy={snapshot.busy} onCreate={id=>action('artifactCreate',id)}/></section>;
 const receipt=snapshot.creativeRequest;
 const failure=receipt?.status==='failed'&&receipt.requestID===request?.requestID&&(!selection||receipt.id===selection.id)?receipt.error:'';
 return <div className="desktop-artifact-gallery" data-creative-tab={tab}><ArtifactGallery title={ui('Artifacts')} header="unpinned" items={items} layout={layout} listing={imagePrompts?promptListing:templates&&filtered.length?<CreativeGallery entries={filtered} layout={layout} locale={locale} reduced={snapshot.reducedMotion} suspended={!!selection} busy={snapshot.busy||!!request?.pending} onOpen={setSelected} onUse={useEntry}/>:undefined} emptyListing={imagePrompts?promptListing:undefined} searchQuery={query} isLoading={false}
  tabs={<Tabs.Root value={tab} onValueChange={changeTab}><Tabs.List aria-label={ui('产物视图')}><Tabs.Tab value="files">{ui('我的产物')}</Tabs.Tab>{inspiration&&<Tabs.Tab value="templates">{ui('动态灵感')}</Tabs.Tab>}{inspiration&&<Tabs.Tab value="prompts">{ui('静帧灵感')}</Tabs.Tab>}</Tabs.List></Tabs.Root>}
  search={{value:query,onChange:setQuery,onClear:()=>setQuery(''),placeholder:ui(imagePrompts?'搜索提示词、作者或标签':templates?'搜索效果':'Search artifacts'),label:ui(imagePrompts?'搜索提示词、作者或标签':templates?'搜索效果':'Search artifacts')}}
  viewToggle={{value:layout,onChange:setLayout,listLabel:ui('List'),gridLabel:ui('Grid')}}
  actions={!imagePrompts&&(templates||snapshot.files?.length>0)?<Menu.Root><Menu.Trigger render={<Button iconOnly variant="ghost" size="sm" icon="Sliders" aria-label={ui('Filter by')}/>}/><Menu.Popup align="end">{[{id:'all',title:ui('All')},...filters].map(type=><Menu.Item key={type.id} checked={(templates?category:kind)===type.id} indicator="radio" onClick={()=>templates?setCategory(type.id):setKind(type.id)}>{type.title}</Menu.Item>)}</Menu.Popup></Menu.Root>:undefined}
  hero={imagePrompts?<PromptFilters entries={prompts} tag={promptTag} onTag={setPromptTag} locale={locale}/>:templates?<><CreativeHero family={family} locale={locale} reduced={snapshot.reducedMotion} suspended={!!selection} onBrowse={value=>{setFamily(value);setCategory('all');}}/><div className="creative-library-heading"><Menu.Root><Menu.Trigger render={<Button variant="ghost" size="sm" icon="Sliders"/>}>{ui(family==='all'?'全部效果':family==='mg'?'MG 风格':family==='remocn'?'Remocn':'镜头效果')}</Menu.Trigger><Menu.Popup align="start">{[['all','全部效果'],['mg','MG 风格'],['shotcraft','镜头效果'],['remocn','Remocn']].map(([id,title])=><Menu.Item key={id} indicator="radio" checked={family===id} onClick={()=>{setFamily(id);setCategory('all');}}>{ui(title)}</Menu.Item>)}</Menu.Popup></Menu.Root></div></>:creationCategories}
  filterActive={imagePrompts?promptTag!=='all':templates?category!=='all'||family!=='all':kind!=='all'} emptyState={templates?<p className="creative-empty">{ui('暂无可用效果')}</p>:<ArtifactEmptyState/>}
  primaryAction={<ArtifactNewButton/>} banner={snapshot.error||(imagePrompts?promptLibrary.error:library.error)||failure?<p role="alert" className="text-danger">{snapshot.error||(imagePrompts?promptLibrary.error:library.error)||failure}</p>:undefined}/>
  <Dialog.Root open={!!selection} onOpenChange={open=>{if(!open)setSelected(null);}}><Dialog.Popup size="lg" className="creative-detail"><Dialog.Header>{selection&&creativeText(selection.title,locale)}</Dialog.Header>{selection&&<><div className="creative-detail-player"><CreativePlayer entry={selection} locale={locale} reduced={snapshot.reducedMotion}/></div>{selection.description&&<p className="creative-detail-description">{creativeText(selection.description,locale)}</p>}<div className="creative-detail-footer"><div className="creative-detail-navigation"><Button iconOnly variant="ghost" size="sm" icon="ArrowLeft" aria-label={ui('上一个效果')} disabled={filtered.findIndex(e=>e.id===selection.id)<=0} onClick={()=>setSelected(filtered[filtered.findIndex(e=>e.id===selection.id)-1]?.id||selection.id)}/><Button iconOnly variant="ghost" size="sm" icon="ArrowRight" aria-label={ui('下一个效果')} disabled={filtered.findIndex(e=>e.id===selection.id)>=filtered.length-1} onClick={()=>setSelected(filtered[filtered.findIndex(e=>e.id===selection.id)+1]?.id||selection.id)}/><span>{creativeText(selection.categoryTitle,locale)}</span></div><Button variant="primary" disabled={snapshot.busy||!!request?.pending} onClick={()=>useEntry(selection)}>{ui('以此创作')}</Button></div>{failure&&<p role="alert" className="text-danger">{failure}</p>}</>}</Dialog.Popup></Dialog.Root>
 </div>;
}
