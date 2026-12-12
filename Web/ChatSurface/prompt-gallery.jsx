import React,{memo,useCallback,useEffect,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {motion} from 'motion/react';
import {Button,Dialog,Icon,Menu,TextArea} from '@desktop/ui';
import {formatInterfaceMessage} from './localization.mjs';
import {promptImages,promptMedia,promptTags,promptWallScale,promptWorldBounds} from './prompt-model.mjs';
// Folia's actual fixed-world geometry, re-gearing, camera and pointer engines.
// Music/profile/transport stores stay outside this host adapter.
import {createQueueLayout} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/app/lattice/wallLayout.ts';
import {useLatticePosterSelection} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/app/lattice/useLatticePosterSelection.ts';
import {overlaps,toBounds} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/wall/layout.ts';
import {findNearestInstance,pickAdjacentInstance} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/wall/wallNavigation.ts';
import {useWallCameraPan} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/wall/useWallCameraPan.ts';
import {useWallPointerPan} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/wall/useWallPointerPan.ts';
import {formatWorldTransform} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/wall/wallView.ts';
import {WALL_REFLOW_SPRING} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/wall/wallReflowMotion.ts';
import {ENTRANCE_LIFT} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/app/lattice/tileMotion.ts';
import {useLatticeChromeDisclosure} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/app/lattice/useLatticeChromeDisclosure.ts';
import {useLatticeExpansionSettled} from '../../Resources/Reference/PromptLibrary/folia-major/src/components/app/lattice/useLatticeExpansionSettled.ts';

const METRICS={cellSize:128,gap:8},OVERSCAN=500;
const text=(message,locale,values)=>formatInterfaceMessage({defaultMessage:message},values,locale);

export function PromptFilters({entries,tag,onTag,locale}){
 const tags=useMemo(()=>promptTags(entries),[entries]),ui=(message,values)=>text(message,locale,values);
 if(!tags.length)return null;
 return <div className="prompt-filter-tags"><Button size="sm" variant={tag==='all'?'secondary':'ghost'} onClick={()=>onTag('all')}>{ui('全部')}</Button>{tags.slice(0,5).map(({tag:value})=><Button key={value} size="sm" variant={tag===value?'secondary':'ghost'} onClick={()=>onTag(tag===value?'all':value)}>{value}</Button>)}{tags.length>5&&<Menu.Root><Menu.Trigger render={<Button variant="ghost" size="sm" icon="Sliders"/>}>{tag!=='all'&&!tags.slice(0,5).some(item=>item.tag===tag)?tag:ui('更多标签')}</Menu.Trigger><Menu.Popup align="end">{tags.map(({tag:value,count})=><Menu.Item key={value} checked={tag===value} indicator="radio" onClick={()=>onTag(value)}>{value}<span className="prompt-tag-count">{count}</span></Menu.Item>)}</Menu.Popup></Menu.Root>}</div>;
}

export function PromptGallery({entries,edits={},revision,layout,locale,dark,reduced,busy,receipt,action}){
 const[detail,setDetail]=useState(null),[request,setRequest]=useState(null),[copied,setCopied]=useState(null);
 const pending=useRef(false),requestRef=useRef(null);
 const ui=(message,values)=>text(message,locale,values),selection=entries.find(entry=>entry.id===detail);
 useEffect(()=>{setDetail(null);setRequest(null);setCopied(null);pending.current=false;requestRef.current=null;},[revision]);
 useEffect(()=>{
  const latest=requestRef.current;
  if(!latest||receipt?.requestID!==latest.requestID||receipt.id!==latest.id)return;
  if(['copied','opened','failed','prepared'].includes(receipt.status)){
   pending.current=false;setRequest({...latest,pending:false,error:receipt.status==='failed'?receipt.error:''});
   if(receipt.status==='copied')setCopied(latest.id);
  }
 },[receipt]);
 const send=useCallback((kind,entry,target,prompt)=>{
  if(pending.current||(kind==='promptUse'&&busy))return;
  const next={id:entry.id,requestID:crypto.randomUUID(),pending:true,error:''};
  pending.current=true;requestRef.current=next;setRequest(next);setCopied(null);
  action(kind,{id:entry.id,revision,requestID:next.requestID,...target?{target}: {},...prompt!==undefined?{prompt}: {}});
 },[action,busy,revision]);
 const open=useCallback(id=>setDetail(id),[]);
 const edit=useCallback((entry,prompt)=>{setCopied(null);action('promptEdit',{id:entry.id,revision,requestID:crypto.randomUUID(),prompt});},[action,revision]);
 const sendRef=useRef(send);sendRef.current=send;
 const useEntry=useCallback(entry=>sendRef.current('promptUse',entry),[]);
 return <section className="prompt-gallery" aria-label={ui('静帧灵感')} aria-describedby="prompt-gallery-help" data-prompt-revision={revision}>
  <p id="prompt-gallery-help" className="sr-only">{ui(layout==='list'?'选择图片查看完整提示词':'拖动浏览 · 方向键移动 · Enter 展开 · Esc 收起')}</p>
  {request?.error&&!selection&&<p role="alert" className="prompt-request-error">{request.error}</p>}
  {entries.length===0?<div className="prompt-gallery-empty" role="status"><Icon name="Search" size="xl"/><p>{ui('没有匹配的提示词')}</p></div>:layout==='list'?<PromptList entries={entries} locale={locale} onOpen={open}/>:<PromptWall entries={entries} locale={locale} dark={dark} reduced={reduced} busy={busy||!!request?.pending} onOpen={open} onUse={useEntry} suspended={!!selection}/>}
  <Dialog.Root open={!!selection} onOpenChange={value=>{if(!value)setDetail(null);}}><Dialog.Popup className="prompt-detail" size="xl"><Dialog.Header><div className="prompt-detail-heading"><span className="prompt-detail-title" title={selection?.title}>{selection?.title}</span><span className="prompt-detail-author">{selection?.author}</span></div></Dialog.Header>{selection&&<PromptDetail editedPrompt={edits[revision+':'+selection.id]} onEdit={prompt=>edit(selection,prompt)} entry={selection} reduced={reduced} locale={locale} busy={busy||!!request?.pending} copied={copied===selection.id} error={request?.id===selection.id?request.error:''} onCopy={prompt=>send('promptCopy',selection,undefined,prompt)} onUse={prompt=>send('promptUse',selection,undefined,prompt)} onSource={target=>send('promptSource',selection,target)} onPrevious={()=>setDetail(entries[entries.findIndex(entry=>entry.id===selection.id)-1]?.id)} onNext={()=>setDetail(entries[entries.findIndex(entry=>entry.id===selection.id)+1]?.id)} first={entries[0]?.id===selection.id} last={entries.at(-1)?.id===selection.id}/>}</Dialog.Popup></Dialog.Root>
 </section>;
}

function PromptList({entries,locale,onOpen}){
 const[limit,setLimit]=useState(24),tail=useRef(null),identity=entries.map(entry=>entry.id).join('|');
 useEffect(()=>setLimit(24),[identity]);
 useEffect(()=>{const target=tail.current;if(!target||limit>=entries.length)return;const observer=new IntersectionObserver(records=>{if(records.some(record=>record.isIntersecting))setLimit(value=>Math.min(entries.length,value+24));},{rootMargin:'200px'});observer.observe(target);return()=>observer.disconnect();},[entries.length,limit]);
 return <><ul className="prompt-list">{entries.slice(0,limit).map(entry=><li key={entry.id}><button type="button" data-prompt-entry={entry.id} onClick={()=>onOpen(entry.id)}><img src={promptMedia(entry.poster)} alt="" loading="lazy" decoding="async"/><span><strong>{entry.title}</strong><small>{entry.author}</small><span>{entry.prompt}</span></span><Icon name="ArrowUpRight" size="sm"/></button></li>)}</ul>{limit<entries.length&&<div ref={tail} className="creative-load-sentinel" aria-hidden="true"/>}</>;
}

function PromptDetail({entry,editedPrompt,onEdit,locale,reduced,busy,copied,error,onCopy,onUse,onSource,onPrevious,onNext,first,last}){
 const[editor,setEditor]=useState({id:entry.id,text:editedPrompt??entry.prompt,open:false}),[media,setMedia]=useState({id:entry.id,index:0}),copyRef=useRef(null),bodyRef=useRef(null);
 const ui=message=>text(message,locale),promptText=editor.id===entry.id?editor.text:(editedPrompt??entry.prompt),empty=!promptText.trim(),images=promptImages(entry),index=media.id===entry.id?Math.min(media.index,images.length-1):0;
 // Resolve the next entry's first image in this render. A passive reset would
 // briefly pair the new prompt with the previous entry's image index.
 if(media.id!==entry.id)setMedia({id:entry.id,index:0});
 if(editor.id!==entry.id)setEditor({id:entry.id,text:editedPrompt??entry.prompt,open:false});
 const changePrompt=value=>{if(new TextEncoder().encode(value).length>28000)return;setEditor({id:entry.id,text:value,open:true});onEdit(value);};
 useLayoutEffect(()=>{if(copyRef.current)copyRef.current.scrollTop=0;if(bodyRef.current)bodyRef.current.scrollTop=0;},[entry.id]);
 const moveImage=next=>setMedia({id:entry.id,index:Math.max(0,Math.min(images.length-1,next))});
 const caption=entry.generatedCover?ui('图库补图，非原作者原图'):entry.imageCaptions?.[index]||entry.imageCaption||ui('作品图片');
 const mediaKeys=event=>{
  if(event.target!==event.currentTarget||event.altKey||event.ctrlKey||event.metaKey||event.nativeEvent.isComposing||images.length<2)return;
  if(event.key==='ArrowLeft'||event.key==='ArrowRight'){event.preventDefault();event.stopPropagation();moveImage(index+(event.key==='ArrowRight'?1:-1));}
 };
 return <><div ref={bodyRef} className="prompt-detail-body" data-prompt-detail-entry={entry.id} data-reduced={reduced||undefined}>
  <figure className="prompt-detail-image"><div className="prompt-detail-media" role="group" tabIndex={0} aria-label={ui('图片预览')} aria-keyshortcuts={images.length>1?'ArrowLeft ArrowRight':undefined} onKeyDown={mediaKeys}><PromptDetailImage key={entry.id+':'+images[index]} source={images[index]} alt={entry.imageCaptions?.[index]||entry.title} locale={locale} reduced={reduced}/></div><figcaption><span>{caption}</span>{images.length>1&&<div><Button iconOnly variant="ghost" size="sm" icon="ArrowLeft" aria-label={ui('上一张图片')} disabled={index===0} onClick={()=>moveImage(index-1)}/><span aria-live="polite">{index+1} / {images.length}</span><Button iconOnly variant="ghost" size="sm" icon="ArrowRight" aria-label={ui('下一张图片')} disabled={index===images.length-1} onClick={()=>moveImage(index+1)}/></div>}</figcaption></figure>
  <div ref={copyRef} className="prompt-detail-copy">{entry.description&&<p className="prompt-detail-description">{entry.description}</p>}{entry.tags?.length>0&&<div className="prompt-detail-tags">{entry.tags.map(tag=><span key={tag}>{tag}</span>)}</div>}<section aria-label={ui('图片描述')}><div className="prompt-detail-edit-heading"><h3>{ui(promptText===entry.prompt?'原提示词':'图片描述')}</h3><div>{promptText!==entry.prompt&&<Button variant="ghost" size="sm" disabled={busy} onClick={()=>changePrompt(entry.prompt)}>{ui('恢复原文')}</Button>}<Button variant="ghost" size="sm" icon={editor.open?'Check':'Edit'} disabled={busy} onClick={()=>setEditor(value=>({...value,open:!value.open}))}>{ui(editor.open?'完成编辑':'编辑描述')}</Button></div></div>{editor.open?<TextArea className="prompt-detail-editor" aria-label={ui('图片描述')} value={promptText} maxLength={28000} rows={12} onChange={event=>changePrompt(event.target.value)}/>:<pre tabIndex={0}>{promptText}</pre>}</section>{entry.negativePrompt&&<section aria-label={ui('反向提示词')}><h3>{ui('反向提示词')}</h3><pre tabIndex={0}>{entry.negativePrompt}</pre></section>}{entry.model&&<p className="prompt-detail-model" title={entry.modelVersion}>{ui('原作标注模型')} · {entry.model}</p>}<div className="prompt-detail-sources"><Button variant="ghost" size="sm" icon="ArrowUpRight" disabled={busy||!entry.originalURL} onClick={()=>onSource('original')}>{ui('作者原帖')}</Button><Button variant="ghost" size="sm" icon="ArrowUpRight" disabled={busy} onClick={()=>onSource('archive')}>{ui('Gloria 灵感库')}</Button></div></div>
 </div><div className="prompt-detail-footer"><div className="prompt-detail-navigation"><Button iconOnly variant="ghost" size="sm" icon="ArrowLeft" aria-label={ui('上一条提示词')} disabled={first} onClick={onPrevious}/><Button iconOnly variant="ghost" size="sm" icon="ArrowRight" aria-label={ui('下一条提示词')} disabled={last} onClick={onNext}/></div><div><Button variant="secondary" size="sm" icon={copied?'Check':'Copy'} disabled={busy||empty} onClick={()=>onCopy(promptText)}>{ui(copied?'已复制':'复制提示词')}</Button><Button variant="primary" size="sm" disabled={busy||empty} onClick={()=>onUse(promptText)}>{ui('以此创作')}</Button></div></div>{error&&<p className="prompt-request-error" role="alert">{error}</p>}</>;
}

function PromptDetailImage({source,alt,locale,reduced}){
 const[status,setStatus]=useState('loading'),[attempt,setAttempt]=useState(0),imageRef=useRef(null),alive=useRef(true);
 const ui=message=>text(message,locale);
 useEffect(()=>{alive.current=true;return()=>{alive.current=false;};},[]);
 const loaded=async event=>{
  const image=event.currentTarget;
  try{if(image.decode)await image.decode();if(alive.current&&imageRef.current===image)setStatus(image.naturalWidth>0?'ready':'failed');}
  catch{if(alive.current&&imageRef.current===image)setStatus('failed');}
 };
 const retry=()=>{setStatus('loading');setAttempt(value=>value+1);};
 return <div className="prompt-detail-image-stage" data-image-status={status} data-reduced={reduced||undefined} aria-busy={status==='loading'}>
  <img ref={imageRef} key={attempt} src={source} alt={alt} decoding="async" onLoad={loaded} onError={event=>{if(imageRef.current===event.currentTarget)setStatus('failed');}}/>
  {status==='loading'&&<span className="prompt-detail-image-state" role="status">{ui('正在加载图片')}</span>}
  {status==='failed'&&<div className="prompt-detail-image-state" role="alert"><span>{ui('图片暂时无法显示')}</span><Button variant="ghost" size="sm" icon="ArrowClockwise" onClick={retry}>{ui('重试')}</Button></div>}
 </div>;
}

// Embedded adaptation of PosterWall: the original engine owns positions,
// block re-gearing, camera easing, pointer classification, inertia and culling.
// Local state here is only this page's viewport/focus; native owns every task.
function PromptWall({entries,locale,dark,reduced,busy,onOpen,onUse,suspended}){
 const containerRef=useRef(null),worldRef=useRef(null),cameraRef=useRef({x:34,y:36,scale:.64}),viewportRef=useRef({width:1000,height:650}),frameRef=useRef(null);
 const[measured,setMeasured]=useState(false),[bounds,setBounds]=useState(()=>promptWorldBounds(cameraRef.current,viewportRef.current)),[entranceDone,setEntranceDone]=useState(false),[visible,setVisible]=useState(!document.hidden);
 const focusRef=useRef(null),pendingFocus=useRef(false),latest=useRef(null),ui=message=>text(message,locale);
 const wall=useMemo(()=>createQueueLayout(entries.length,METRICS),[entries.length]);
 const[selection,setSelection]=useLatticePosterSelection(entries,wall),[focusSelection,setFocusSelection]=useLatticePosterSelection(entries,wall);
 const active=selection?.instance||null,focused=focusSelection?.instance||null;focusRef.current=focused;
 const applyCamera=useCallback((camera,update=false)=>{cameraRef.current=camera;if(worldRef.current)worldRef.current.style.transform=formatWorldTransform(camera.x,camera.y,camera.scale);if(update&&frameRef.current===null)frameRef.current=requestAnimationFrame(()=>{frameRef.current=null;setBounds(promptWorldBounds(cameraRef.current,viewportRef.current));});},[]);
 const reserveBounds=useCallback(camera=>setBounds(current=>{
  const destination=promptWorldBounds(camera,viewportRef.current);
  if(destination.left>=current.left&&destination.right<=current.right&&destination.top>=current.top&&destination.bottom<=current.bottom)return current;
  const merged={left:Math.min(current.left,destination.left),right:Math.max(current.right,destination.right),top:Math.min(current.top,destination.top),bottom:Math.max(current.bottom,destination.bottom)};
  return (merged.right-merged.left)*(merged.bottom-merged.top)>(destination.right-destination.left)*(destination.bottom-destination.top)*3?destination:merged;
 }),[]);
 const {panTo,stopPan,animationRef}=useWallCameraPan({cameraRef,viewportRef,reducedMotion:reduced||!visible||suspended,applyCamera,reserveBounds});
 const pointer=useWallPointerPan({applyCamera,animationRef,stopPan,containerRef,reducedMotion:reduced||!visible||suspended,overscan:OVERSCAN,bounds,cameraRef,getWorldBounds:promptWorldBounds,viewportRef});
 const reflow=useMemo(()=>active?wall.grown(active):new Map(),[active,wall]);
 const instances=useMemo(()=>{if(!measured)return [];const drawn=wall.near(bounds,OVERSCAN).posters;for(const keep of [active,focused])if(keep&&!drawn.some(instance=>instance.instanceId===keep.instanceId))drawn.push(keep);return drawn;},[active,bounds,focused,measured,wall]);
 latest.current={wall,instances,entries,reflow,active};
 useLayoutEffect(()=>{
  const container=containerRef.current;if(!container)return;
  const observer=new ResizeObserver(([entry])=>{
   const before=viewportRef.current;viewportRef.current={width:entry.contentRect.width,height:entry.contentRect.height};
   stopPan();const scale=promptWallScale(entry.contentRect.width),camera=cameraRef.current;
   const center={x:(before.width/2-camera.x)/camera.scale,y:(before.height/2-camera.y)/camera.scale};
   applyCamera(measured?{x:entry.contentRect.width/2-center.x*scale,y:entry.contentRect.height/2-center.y*scale,scale}:{...camera,scale},true);setMeasured(true);
  });observer.observe(container);return()=>observer.disconnect();
 },[applyCamera,measured,stopPan]);
 useEffect(()=>()=>{if(frameRef.current!==null)cancelAnimationFrame(frameRef.current);},[]);
 useEffect(()=>{if(!measured||entranceDone)return;if(reduced){setEntranceDone(true);return;}const timer=setTimeout(()=>setEntranceDone(true),1100);return()=>clearTimeout(timer);},[entranceDone,measured,reduced]);
 useEffect(()=>{
  const change=()=>{setVisible(!document.hidden);if(document.hidden)stopPan();};document.addEventListener('visibilitychange',change);
  const observer=new IntersectionObserver(records=>{const onscreen=records.some(record=>record.isIntersecting);setVisible(onscreen&&!document.hidden);if(!onscreen)stopPan();});if(containerRef.current)observer.observe(containerRef.current);
  return()=>{document.removeEventListener('visibilitychange',change);observer.disconnect();};
 },[stopPan]);
 useEffect(()=>{if(suspended)stopPan();},[stopPan,suspended]);
 const grownRect=active?(reflow.get(active.instanceId)||active):null;
 const seatedRef=useRef({entries,id:selection?.tile.id,rect:grownRect});
 useLayoutEffect(()=>{
  const before=seatedRef.current;seatedRef.current={entries,id:selection?.tile.id,rect:grownRect};
  if(before.entries===entries||before.id!==selection?.tile.id||!before.rect||!grownRect)return;
  const dx=grownRect.x-before.rect.x,dy=grownRect.y-before.rect.y;if(!dx&&!dy)return;
  const camera=cameraRef.current;if(!overlaps(toBounds(before.rect),promptWorldBounds(camera,viewportRef.current)))return;
  stopPan();const moved={x:camera.x-dx*camera.scale,y:camera.y-dy*camera.scale,scale:camera.scale};reserveBounds(moved);applyCamera(moved,true);
 },[applyCamera,entries,grownRect,reserveBounds,selection?.tile.id,stopPan]);
 const focus=useCallback((instance,requestDOM=true)=>{focusRef.current=instance;pendingFocus.current=requestDOM&&!!instance;const tile=instance?latest.current.entries[instance.queueIndex]:null;setFocusSelection(tile?{instance,tile}:null);},[setFocusSelection]);
 const expand=useCallback(instanceId=>{const state=latest.current,instance=state.instances.find(item=>item.instanceId===instanceId);if(!instance)return;focus(instance);setSelection({instance,tile:state.entries[instance.queueIndex]});panTo(state.wall.grown(instance).get(instanceId)||instance);},[focus,panTo,setSelection]);
 const close=useCallback(()=>{const current=latest.current.active;setSelection(null);if(current){focus(current);panTo(current);}else containerRef.current?.focus({preventScroll:true});},[focus,panTo,setSelection]);
 useEffect(()=>{
  if(!focused||!pendingFocus.current)return;let timer=null;const frame=requestAnimationFrame(()=>{timer=setTimeout(()=>{const node=worldRef.current?.querySelector('[data-instance-id="'+focused.instanceId+'"]');if(!node)return;pendingFocus.current=false;if(!node.contains(document.activeElement))node.focus({preventScroll:true});},0);});return()=>{cancelAnimationFrame(frame);if(timer!==null)clearTimeout(timer);};
 },[focused,instances]);
 const keyDown=event=>{
  if(suspended||event.nativeEvent.isComposing||event.altKey||event.ctrlKey||event.metaKey)return;
  if(event.key==='Escape'){event.preventDefault();event.stopPropagation();close();focus(null);containerRef.current?.focus({preventScroll:true});return;}
  if(event.target.closest('button,input,textarea,select,a'))return;
  const direction={ArrowUp:'up',ArrowDown:'down',ArrowLeft:'left',ArrowRight:'right'}[event.key];if(!direction)return;
  event.preventDefault();event.stopPropagation();const camera=cameraRef.current,viewport=viewportRef.current;
  const current=focusRef.current,seed=current||findNearestInstance(instances,{x:(viewport.width/2-camera.x)/camera.scale,y:(viewport.height/2-camera.y)/camera.scale});if(!seed)return;
  const next=current?pickAdjacentInstance(seed,direction,wall.stepCandidates(seed),METRICS,reflow):seed;if(!next)return;focus(next);panTo(reflow.get(next.instanceId)||next);
 };
 return <div className="prompt-wall-frame"><div className={'prompt-wall lattice-root'+(dark?'':' is-daylight')} data-reduced={reduced||!visible||undefined} data-prompt-wall="true"><div ref={containerRef} className="lattice-field" role="group" tabIndex={0} aria-label={ui('海报磁贴墙')} inert={suspended?true:undefined} onKeyDown={keyDown} onFocusCapture={event=>{const node=event.target.closest('[data-instance-id]');const instance=instances.find(item=>item.instanceId===node?.dataset.instanceId);if(instance)focus(instance,false);}} onPointerDown={pointer.onPointerDown} onPointerMove={pointer.onPointerMove} onPointerUp={pointer.onPointerUp} onPointerCancel={pointer.onPointerCancel} onLostPointerCapture={event=>{if(event.target===event.currentTarget)pointer.onPointerCancel(event);}} onClickCapture={pointer.onClickCapture}><div ref={worldRef} className="lattice-world">{instances.map(instance=><PromptPoster key={instance.instanceId+':'+entries[instance.queueIndex].id} entry={entries[instance.queueIndex]} index={instance.queueIndex} instance={instance} rect={reflow.get(instance.instanceId)||instance} expanded={active?.instanceId===instance.instanceId} focused={focused?.instanceId===instance.instanceId} reduced={reduced||!visible} entranceDelay={entranceDone?null:Math.min(.34,(Math.max(0,instance.x-bounds.left)+Math.max(0,instance.y-bounds.top))/136*.03)} locale={locale} busy={busy} onExpand={expand} onOpen={onOpen} onUse={onUse}/>)}</div></div>{active&&<div className="prompt-wall-collapse"><Button variant="secondary" size="sm" icon="X" onClick={close}>{ui('收起')}</Button></div>}</div></div>;
}

const PromptPoster=memo(function PromptPoster({entry,index,instance,rect,expanded,focused,reduced,entranceDelay,locale,busy,onExpand,onOpen,onUse}){
 const chrome=useLatticeChromeDisclosure(expanded),[settled,onAnimationComplete]=useLatticeExpansionSettled(expanded,!!reduced),[failed,setFailed]=useState(false);
 const pop=!expanded&&(chrome.hovered||focused),landingDelay=useRef(entranceDelay).current,initialRect=useRef(rect).current;
 const reGeared=expanded||rect.x!==initialRect.x||rect.y!==initialRect.y||rect.width!==initialRect.width||rect.height!==initialRect.height;
 const landing=entranceDelay===null||reGeared?null:landingDelay;
 const ui=message=>text(message,locale);
 const transition=reduced?{duration:0}:landing===null?{...WALL_REFLOW_SPRING,opacity:{duration:.26},scaleX:{duration:.3,ease:'easeOut'},scaleY:{duration:.3,ease:'easeOut'}}:{type:'spring',stiffness:360,damping:24,delay:landing,opacity:{duration:.24,delay:landing}};
 return <motion.article ref={chrome.articleRef} className={'lattice-poster prompt-poster'+(expanded?' is-expanded':'')+(focused?' is-focused':'')} data-instance-id={instance.instanceId} data-prompt-entry={entry.id} data-prompt-expanded={expanded||undefined} initial={reduced?false:landing===null?{x:rect.x,y:rect.y,width:rect.width,height:rect.height,opacity:0,scale:.94}:{x:rect.x,y:rect.y-ENTRANCE_LIFT,width:rect.width,height:rect.height,opacity:0,scale:.88}} animate={{x:rect.x,y:rect.y,width:rect.width,height:rect.height,opacity:1,scale:1,scaleX:pop?(rect.width+METRICS.gap*2)/rect.width:1,scaleY:pop?(rect.height+METRICS.gap*2)/rect.height:1}} transition={transition} style={{zIndex:expanded?20:pop?10:undefined}} onAnimationComplete={onAnimationComplete} onPointerEnter={chrome.onPointerEnter} onPointerLeave={chrome.onPointerLeave} onPointerDownCapture={chrome.onPointerDownCapture} onFocusCapture={chrome.onFocusCapture} onBlurCapture={chrome.onBlurCapture} role={expanded?'group':'button'} tabIndex={0} aria-expanded={expanded} aria-label={entry.title+' · '+entry.author} onClick={event=>{if(event.target.closest('button,input,a')||event.detail>1)return;if(!expanded)onExpand(instance.instanceId);else chrome.toggleTouch();}} onKeyDown={event=>{if(event.target!==event.currentTarget)return;if(event.key==='Enter'||event.key===' '){event.preventDefault();event.stopPropagation();if(event.repeat)return;if(!expanded)onExpand(instance.instanceId);else onOpen(entry.id);}}}>
  {!failed?<img className="prompt-poster-cover" src={promptMedia(entry.poster)} alt="" draggable={false} decoding="async" onError={()=>setFailed(true)}/>:<div className="prompt-poster-failed"><Icon name="Image" size="xl"/><span>{ui('图片暂时无法显示')}</span></div>}
  <span className="lattice-poster-shade"/><span className="prompt-poster-badge">{String(index+1).padStart(2,'0')}</span>
  <div className="prompt-poster-title"><h3>{entry.title}</h3><p>{entry.author}</p></div>
  {expanded&&<div className="prompt-poster-controls"><p>{settled?entry.prompt:""}</p><div><Button variant="ghost" size="sm" onClick={()=>onOpen(entry.id)}>{ui('查看提示词')}</Button><Button variant="ghost" size="sm" disabled={busy} onClick={()=>onUse(entry)}>{ui('以此创作')}</Button></div></div>}
 </motion.article>;
},(previous,next)=>Object.keys(next).every(key=>key==='rect'?previous.rect.x===next.rect.x&&previous.rect.y===next.rect.y&&previous.rect.width===next.rect.width&&previous.rect.height===next.rect.height:key==='instance'?previous.instance.instanceId===next.instance.instanceId:key==='entry'?['id','title','author','poster','prompt'].every(field=>previous.entry[field]===next.entry[field]):key==='entranceDelay'?true:previous[key]===next[key]));
