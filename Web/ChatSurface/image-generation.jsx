import React,{useContext,useEffect,useLayoutEffect,useRef,useState} from 'react';
import {cl as Button} from '@reference/sidebar-ui';
import {Icon} from './reference-compat.jsx';
import {ProviderThinkingMark} from './provider-mark.jsx';
import {Shimmer} from './shimmer.jsx';
import {ui} from './localization.mjs';
import {RendererEnvironment} from './renderer-host.jsx';

const mobileImagePath=/^\/mobile-image\/[1-9][0-9]*\/[0-9a-f]{64}$/;

export function ImageGeneration({data,onAction,reduced=false,compact=false,bot=false,provider}){
 const {dark}=useContext(RendererEnvironment);
 const host=useRef(null),visible=useRef(false),sawRunning=useRef(false);
 const [inView,setInView]=useState(false);
 const [width,setWidth]=useState(0);
 const [media,setMedia]=useState(null);
 const [reload,setReload]=useState(null);
 const source=data.image||'';
 const mobile=!!data.mobile;
 const activeProvider=provider||data.provider||'pi';
 const customMark=activeProvider==='codex'||activeProvider==='antigravity';
 const retryable=mobile&&data.status!=='failed'&&data.status!=='stopped'&&mobileImagePath.test(source);
 const attempt=retryable&&reload?.source===source?reload.attempt:0;
 const imageURL=attempt?`${source}?retry=${attempt}`:source;
 const current=imageURL&&media?.source===imageURL?media:null;
 const ready=!!current?.ratio;
 const stopped=data.status==='stopped';
 const error=data.status==='failed'||current?.failed;
 const running=data.status==='running';
 const waiting=!ready&&!error&&!stopped;
 const heightLimit=compact?200:bot?480:540;
 const placeholderMax=compact?148:bot?268:320;
 const placeholderMin=compact?104:164;
 const requestedRatio=Math.max(0.45,Math.min(2.4,data.requestedRatio||data.ratio||(bot?4/3:4/3)));
 const ratio=current?.ratio||data.ratio||requestedRatio;
 const reveal=!!current?.reveal&&inView&&!reduced;
 const freshFade=!!current?.freshFade&&!reveal&&inView&&!reduced;
 const settleReveal=()=>setMedia(previous=>previous?.source===imageURL&&(previous.reveal||previous.freshFade)
  ?{...previous,reveal:false,freshFade:false}:previous);

 useLayoutEffect(()=>{
  if(running)sawRunning.current=true;
 },[running]);
 useLayoutEffect(()=>{
  if(!inView||reduced)settleReveal();
 },[inView,reduced,imageURL]);
 useLayoutEffect(()=>{
  const node=host.current;
  const measure=()=>setWidth(node.clientWidth);
  measure();
  const observer=new ResizeObserver(measure);
  observer.observe(node);
  return()=>observer.disconnect();
 },[]);
 useEffect(()=>{
  const node=host.current;
  let intersecting=false;
  const update=()=>{
   visible.current=intersecting&&document.visibilityState!=='hidden';
   setInView(visible.current);
  };
  const observer=new IntersectionObserver(([entry])=>{intersecting=entry.isIntersecting;update();});
  observer.observe(node);
  document.addEventListener('visibilitychange',update);
  return()=>{
   observer.disconnect();
   document.removeEventListener('visibilitychange',update);
  };
 },[]);

 const animate=waiting&&inView&&!reduced;
 const state=error?'failed':stopped?'stopped':ready?'completed':running?'running':'loading';
 const label=running?(data.editing?ui('正在修改图片'):ui('正在生成图片')):ui('正在载入图片');
 const canOpen=data.canPreview!==false;
 const open=()=>{if((ready||mobile&&error)&&data.fileID&&canOpen)onAction('file',data.fileID);};
 const placeholderMaxWidth=waiting&&!compact&&requestedRatio<1?Math.round(placeholderMax*requestedRatio):undefined;
 const effectiveWidth=width>0?(placeholderMaxWidth?Math.min(width,placeholderMaxWidth):width):0;
 const height=waiting
  ?(effectiveWidth>0?Math.max(placeholderMin,Math.min(placeholderMax,effectiveWidth/requestedRatio)):placeholderMin)
  :ready?(width>0?Math.min(heightLimit,width/ratio):'auto'):'auto';
 const showPlaceholder=waiting||(ready&&reveal);
 const actions=data.fileID&&!stopped&&(ready&&!error||mobile&&!!current?.failed);
 const saveLabel=mobile?data.saveLabel:ui('保存图片');
 const titleBadge=!compact&&ready&&!error&&data.title;

 return <figure ref={host} className="image-generation"
  style={{maxWidth:ready?heightLimit*ratio:placeholderMaxWidth}}
  data-compact={compact} data-bot={bot} data-dark={!!dark} data-provider={activeProvider}
  data-state={state} data-animate={animate} data-reduced={reduced}
  data-reveal={reveal} data-fade={freshFade||undefined}
  aria-label={data.title||ui('生成的图片')}>
  <div className="image-generation-media" style={{height}} aria-busy={waiting}>
   {error||stopped?<div className="image-generation-error" role={error?'alert':'status'}>
    <Icon name={error?'WarningCircle':'Image'} customSize={18}/>
    <span>{stopped?ui('图片生成已停止'):ui(data.error||'图片暂时无法显示，请稍后重试。')}</span>
   </div>:<>
    {showPlaceholder&&<div className={'image-generation-placeholder'+(ready?' is-exiting':'')} aria-hidden="true">
     <div className="image-generation-aurora"/>
     <div className="image-generation-grid"/>
     <div className="image-generation-sweep"/>
     {customMark&&<div className="image-generation-rim"/>}
     <div className="image-generation-center">
      {customMark
       ? <ProviderThinkingMark provider={activeProvider} size={compact?22:30} state={running?'working':'thinking'} reduced={reduced||!animate}/>
       : <span className="image-generation-orb-icon"><Icon name="Image" customSize={compact?16:20}/></span>}
      <span className="image-generation-chip">
       <Shimmer active={animate} paused={!animate}>{label}</Shimmer>
      </span>
     </div>
    </div>}
    {!!source&&<button className={'image-generation-open '+(ready?'is-ready':'')} type="button"
     disabled={!actions||!canOpen} aria-label={ui('预览图片')} onClick={open} onAnimationEnd={settleReveal}>
     <img key={imageURL} src={imageURL} alt={data.title||ui('生成的图片')} draggable={false} loading={mobile?'lazy':undefined}
      onLoad={({currentTarget:image})=>{
       const naturalRatio=image.naturalWidth&&image.naturalHeight?image.naturalWidth/image.naturalHeight:1;
       const canMotion=visible.current&&!reduced;
       setMedia({
        source:imageURL,
        ratio:naturalRatio,
        reveal:sawRunning.current&&canMotion,
        freshFade:!sawRunning.current&&canMotion,
       });
      }}
      onError={()=>setMedia({source:imageURL,failed:true})}/>
     {reveal&&<span className="image-generation-sheen" aria-hidden="true"/>}
    </button>}
   </>}
   {titleBadge&&<span className="image-generation-caption" title={data.title}>{data.title}</span>}
   {actions&&<div className="image-generation-actions">
    {retryable&&current?.failed&&<Button variant="secondary" size="sm" iconOnly icon={<Icon name="ArrowClockwise" customSize={17}/>} aria-label={ui('重试读取')} onClick={()=>setReload({source,attempt:attempt%999999+1})}/>}
    {canOpen&&<Button variant="secondary" size="sm" iconOnly icon={<Icon name="ArrowUpRight" customSize={17}/>} aria-label={ui('预览图片')} onClick={open}/>}
    {saveLabel&&<Button variant="secondary" size="sm" iconOnly icon={<Icon name="ArrowDown" customSize={17}/>} aria-label={saveLabel} onClick={()=>onAction(mobile?'savePhoneFile':'saveFile',data.fileID)}/>}
   </div>}
  </div>
  {waiting&&<span className="sr-only" role="status" aria-live="polite">{label}</span>}
  {ready&&sawRunning.current&&<span className="sr-only" role="status">{ui('图片已生成')}</span>}
 </figure>;
}
