import React,{useCallback,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {cl as Button,Zi as Popover,Qi as TextArea} from '@reference/sidebar-ui';
import {AnimatePresence,motion,useIsPresent} from 'motion/react';
import {Icon} from './reference-compat.jsx';
import {Markdown} from './markdown.jsx';
import {Spark} from './spark.jsx';
import {ui} from './localization.mjs';
import {boundedSelectionHistory,readTranscriptSelection,TranscriptSelectionIntent} from './selection-model.mjs';
import {useSelectionWindow} from './selection-window.jsx';

let sequence=0;
const popupID='selection-assistant';
const highlightID='plaude-reading-selection';
export function SelectionAssistant({sessionID,onAction,bottomInset=0,reduced=false}) {
  const [popup,setPopup]=useState(null),[input,setInput]=useState(''),[copied,setCopied]=useState(false);
  const current=useRef(null),copyTimer=useRef(null);
  const [panel,panelRef]=usePopupElement(popup?.id),[editor,editorRef]=usePopupElement(popup?.id),[answerPane,answerRef]=usePopupElement(popup?.id),[headerMark,headerRef]=usePopupElement(popup?.id),[tailMark,tailRef]=usePopupElement(popup?.id);
  const floating=useSelectionWindow(popup?.id,popup?.expanded,panel,bottomInset);
  const commit=useCallback(value=>{current.current=value;setPopup(value);},[]);
  const close=useCallback((restoreFocus=false)=>{
    const value=current.current;
    if(value?.queryID)onAction('selectionCancel','',{requestID:value.queryID});
    window.CSS?.highlights?.delete(highlightID);
    if(restoreFocus)value?.source.closest('[data-turn-id]')?.focus({preventScroll:true});
    commit(null);setInput('');setCopied(false);
  },[onAction,commit]);
  useLayoutEffect(()=>{
    let timer;const intent=new TranscriptSelectionIntent();
    const read=()=>{
      if(intent.pointer||current.current?.expanded)return;
      const selected=readTranscriptSelection(sessionID);
      if(!selected||!intent.accepts(selected)){if(current.current)close();return;}
      const old=current.current;
      if(old?.text===selected.text&&old.turnID===selected.turnID)return;
      close();commit({...selected,id:'selection-'+Date.now()+'-'+(++sequence),expanded:false,history:[],answer:'',running:false});
    };
    const changed=()=>{intent.changed(window.getSelection());clearTimeout(timer);timer=setTimeout(read,100);};
    const down=event=>{
      if(event.target.closest?.('#'+popupID))return;
      if(current.current)close();
      const target=event.target?.nodeType===1?event.target:event.target?.parentElement;
      const source=event.button===0&&!target?.closest('textarea,input,[contenteditable=true],button,[draggable=true]')?target?.closest('.reference-prose-host'):null;
      intent.begin(source,window.getSelection(),event.pointerId);clearTimeout(timer);
    };
    const up=event=>{if(intent.end(event.pointerId))changed();};
    const cancel=()=>{intent.cancel();clearTimeout(timer);if(current.current&&!current.current.expanded)close();};
    const key=event=>{
      if(event.key==='Escape'&&current.current){event.preventDefault();event.stopPropagation();close(true);}
      else if(event.key==='Tab'&&current.current&&!current.current.expanded&&!event.shiftKey&&!panel.current?.contains(event.target)){event.preventDefault();panel.current?.querySelector('button')?.focus();}
      else if(event.shiftKey&&['ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Home','End','PageUp','PageDown'].includes(event.key)||(event.metaKey||event.ctrlKey)&&event.key.toLowerCase()==='a'){intent.keyboard();changed();}
    };
    const dismiss=()=>close();
    const resize=()=>{if(current.current&&!current.current.expanded)close();};
    const scroll=event=>{if(!event.target.closest?.('#'+popupID)&&current.current&&!current.current.expanded)close();};
    const visibility=()=>{if(document.hidden)close();};
    const receive=event=>{
      const value=current.current;
      if(!value||event.requestID!==value.queryID||event.sequence<=(value.sequence||0))return;
      const done=event.state==='done';
      const history=done?boundedSelectionHistory([...value.history,{role:'user',content:value.question},{role:'assistant',content:event.text}]):value.history;
      commit({...value,answer:event.text||'',running:event.state==='stream',finished:done,error:event.error||null,sequence:event.sequence,history});
    };
    const quoted=result=>{
      const value=current.current;if(!value||![value.id,value.queryID].includes(result.requestID))return;
      if(result.success)close();else commit({...value,error:'quote_limit'});
    };
    window.plaudeSelectionUpdate=receive;window.plaudeSelectionQuoteResult=quoted;window.plaudeDismissSelection=dismiss;
    document.addEventListener('selectionchange',changed);document.addEventListener('pointerdown',down,true);document.addEventListener('pointerup',up);document.addEventListener('pointercancel',cancel);document.addEventListener('dragstart',cancel,true);document.addEventListener('dragenter',cancel,true);document.addEventListener('drop',cancel,true);
    document.addEventListener('keydown',key,true);document.addEventListener('scroll',scroll,true);document.addEventListener('visibilitychange',visibility);
    window.addEventListener('blur',dismiss);window.addEventListener('resize',resize);
    return()=>{
      clearTimeout(timer);clearTimeout(copyTimer.current);close();
      if(window.plaudeSelectionUpdate===receive)delete window.plaudeSelectionUpdate;
      if(window.plaudeSelectionQuoteResult===quoted)delete window.plaudeSelectionQuoteResult;
      if(window.plaudeDismissSelection===dismiss)delete window.plaudeDismissSelection;
      document.removeEventListener('selectionchange',changed);document.removeEventListener('pointerdown',down,true);document.removeEventListener('pointerup',up);document.removeEventListener('pointercancel',cancel);document.removeEventListener('dragstart',cancel,true);document.removeEventListener('dragenter',cancel,true);document.removeEventListener('drop',cancel,true);
      document.removeEventListener('keydown',key,true);document.removeEventListener('scroll',scroll,true);document.removeEventListener('visibilitychange',visibility);
      window.removeEventListener('blur',dismiss);window.removeEventListener('resize',resize);
    };
  },[sessionID,onAction,close,commit]);
  const anchor=useMemo(()=>popup?{contextElement:popup.source,getBoundingClientRect:()=>new DOMRect(popup.anchor.left,popup.anchor.top,popup.anchor.width,popup.anchor.bottom-popup.anchor.top)}:null,[popup?.id]);
  const positioner=floating.rect?{positionMethod:'fixed',disableAnchorTracking:true,collisionAvoidance:{side:'none',align:'none',fallbackAxisSide:'none'},style:{position:'fixed',left:floating.rect.x,top:floating.rect.y,transform:'none'}}:undefined;
  useLayoutEffect(()=>{
    if(!popup?.expanded)return;
    try {if(window.CSS?.highlights&&window.Highlight)window.CSS.highlights.set(highlightID,new Highlight(popup.range));}catch{}
    editor.current?.focus({preventScroll:true});
  },[popup?.id,popup?.expanded]);
  useLayoutEffect(()=>{
    if(editor.current){editor.current.style.height='0px';editor.current.style.height=Math.min(96,editor.current.scrollHeight)+'px';}
  },[input,popup?.expanded,floating.rect?.width,floating.bounds.width]);
  useLayoutEffect(()=>{
    const node=answerPane.current;if(node&&node.scrollHeight-node.scrollTop-node.clientHeight<100)node.scrollTop=node.scrollHeight;
  },[popup?.answer]);
  const expand=()=>{const value=current.current;if(value)commit({...value,expanded:true,error:null});};
  const ask=(question,label=question)=>{
    const value=current.current;if(!value||value.running||!question.trim())return;
    const queryID=value.id+'-query-'+(++sequence);
    commit({...value,expanded:true,queryID,question,questionLabel:label,answer:'',running:true,finished:false,error:null,sequence:0});setInput('');
    onAction('selectionAsk','',{requestID:queryID,text:value.text,turnID:value.turnID,sourceRole:value.sourceRole,question,history:boundedSelectionHistory(value.history)});
  };
  const quote=()=>{const value=current.current;if(value)onAction('selectionQuote','',{requestID:value.id,text:value.text,turnID:value.turnID,sourceRole:value.sourceRole});};
  const stop=()=>{const value=current.current;if(!value?.running)return;onAction('selectionCancel','',{requestID:value.queryID});const history=value.answer.trim()?boundedSelectionHistory([...value.history,{role:'user',content:value.question},{role:'assistant',content:value.answer}]):value.history;commit({...value,history,running:false,queryID:null,finished:false});};
  const copy=()=>{onAction('copyText',popup.answer);setCopied(true);clearTimeout(copyTimer.current);copyTimer.current=setTimeout(()=>setCopied(false),1500);};
  const explain=()=>ask(ui('简洁解释选中文字，结合上下文，必要时给一个例子。'),ui('解释'));
  const translate=()=>ask(ui('将选中文字译成中文；如果原文是中文，译成英文。只返回译文。'),ui('翻译'));
  const error=popup?.error==='source_changed'?ui('原消息已变化，请重新选择文字。'):popup?.error==='quote_limit'?ui('引用内容过长或已满 5 条，请移除一条后重试。'):popup?.error==='empty_answer'?ui('模型没有返回文本，请重试。'):popup?.error==='timeout'?ui('请求超时，请重试。'):popup?.error?ui('暂时无法连接当前模型，请重试。'):'';
  const preserve=event=>{if(event.target.closest('button'))event.preventDefault();};
  const transition={type:'tween',duration:reduced?0:.2,ease:[.165,.84,.44,1]};
  const size=popup?.expanded?{width:floating.rect?.width??384,height:floating.rect?.height,maxWidth:floating.bounds.width,'--selection-max-height':(floating.rect?floating.bounds.bottom-floating.rect.y:floating.bounds.height)+'px','--selection-card-height':(floating.rect?.height??floating.bounds.height)+'px'}:undefined;
  return <AnimatePresence>{popup&&<Popover.Root key={popup.id} open onOpenChange={open=>{if(!open&&current.current?.id===popup.id)close();}}><Popover.Popup positionerProps={positioner} anchor={anchor} side="bottom" align={popup.expanded?'start':'center'} sideOffset={floating.rect?0:8} collisionPadding={{top:12,right:12,bottom:bottomInset+12,left:12}} padding="none" scrollFade={false} initialFocus={popup.expanded?()=>editor.current:false} finalFocus={false} keepFocus={!popup.expanded} ref={panelRef} id={popupID} data-selection-popup="" data-manual-position={Boolean(floating.rect)||undefined} data-manual-size={floating.rect?.height!=null||undefined} data-interacting={floating.interacting||undefined} style={size} role={popup.expanded?'dialog':'toolbar'} aria-label={ui(popup.expanded?'询问选文':'选文操作')} className={'selection-popup font-sans '+(popup.expanded?'selection-card':'selection-toolbar')} render={<SelectionPopupFrame layout={!floating.rect} initial={reduced?false:{opacity:0,scale:.98}} animate={{opacity:1,scale:1}} exit={reduced?{}:{opacity:0,scale:.98}} transition={transition}/>} onPointerDown={preserve}>
    {!popup.expanded?<><Button variant="ghost" size="sm" icon={<Icon name="Quote" customSize={15}/>} onClick={quote}>{ui('引用')}</Button><Button variant="ghost" size="sm" onClick={explain}>{ui('解释')}</Button><Button variant="ghost" size="sm" onClick={translate}>{ui('翻译')}</Button><Button variant="ghost" size="sm" icon={<Icon name="ChatSimple" customSize={15}/>} onClick={expand}>{ui('提问')}</Button>{error&&<p role="alert">{error}</p>}</>:<>
      <header className="selection-card-header" onPointerDown={event=>floating.start(event)} onDoubleClick={event=>{if(!event.target.closest('button'))floating.reset();}}><span className="selection-card-drag" role="button" tabIndex={0} aria-label={ui('移动选文窗口')} onKeyDown={event=>floating.key(event)}><span ref={headerRef} className="selection-mark-slot" aria-hidden="true"/>{ui('询问选文')}</span><Button variant="ghost" size="xs" iconOnly aria-label={ui('关闭选文卡片')} icon={<Icon name="X" customSize={14}/>} onClick={()=>close(true)}/></header>
      <blockquote className="selection-card-source">{popup.text}</blockquote>
      {(popup.running||popup.answer||error)&&<div ref={answerRef} className="selection-card-answer" aria-busy={popup.running}>
        {popup.questionLabel&&!['解释','翻译',ui('解释'),ui('翻译')].includes(popup.questionLabel)&&<p className="selection-card-question">{popup.questionLabel}</p>}
        {popup.answer&&<Markdown text={popup.answer} surface="popover" streaming={popup.running&&!reduced} onAction={onAction} className="selection-answer-markdown"/>}
        {popup.running&&<div className="selection-pending" role="status" aria-label={ui('正在思考…')}><span ref={tailRef} className="selection-mark-slot" aria-hidden="true"/>{!popup.answer&&<span>{ui('正在思考…')}</span>}</div>}
        {error&&<div className="selection-card-error" role="alert"><span>{error}</span>{popup.question&&<Button variant="ghost" size="xs" onClick={()=>ask(popup.question,popup.questionLabel)}>{ui('重试')}</Button>}</div>}
      </div>}
      {popup.answer&&!popup.running&&<div className="selection-result-actions"><Button variant="ghost" size="sm" iconOnly aria-label={ui(copied?'已复制':'复制')} icon={<Icon name={copied?'Check':'Copy'} customSize={15}/>} onClick={copy}/>{popup.finished&&<Button variant="ghost" size="sm" icon={<Icon name="ArrowBendUpLeft" customSize={15}/>} onClick={()=>onAction('selectionContinue','',{requestID:popup.queryID})}>{ui('继续对话')}</Button>}</div>}
      <form className="selection-card-form rounded-composer bg-surface-2 shadow-composer hover:shadow-composer-hover focus-within:shadow-composer-focus transition-shadow duration-base" onSubmit={event=>{event.preventDefault();ask(input);}}><TextArea bare ref={editorRef} value={input} maxLength={4000} rows={1} aria-label={ui('针对选文提问')} placeholder={ui(popup.history.length?'继续问…':'问问这段内容…')} onChange={event=>setInput(event.target.value)} onKeyDown={event=>{if(event.key==='Enter'&&!event.shiftKey&&!event.nativeEvent.isComposing&&event.nativeEvent.keyCode!==229){event.preventDefault();ask(input);}}}/><Button variant={popup.running?'secondary':'brand'} size="sm" iconOnly className="selection-send" type={popup.running?'button':'submit'} disabled={!popup.running&&!input.trim()} aria-label={ui(popup.running?'停止生成':'发送提问')} icon={<Icon name={popup.running?'StopFilled':'ArrowUp'} customSize={16}/>} onClick={popup.running?stop:undefined}/></form>
      <SelectionMark running={popup.running} reduced={reduced} panel={panel} header={headerMark} tail={tailMark} revision={popup.answer}/>
      {['n','e','s','w','ne','se','sw','nw'].map(edge=><span key={edge} className={'selection-resize selection-resize-'+edge} data-resize-edge={edge} onPointerDown={event=>floating.start(event,edge)} {...edge==='se'?{role:'button',tabIndex:0,'aria-label':ui('调整选文窗口大小'),onKeyDown:event=>floating.key(event,true)}:{'aria-hidden':true}}/>)}
    </>}
  </Popover.Popup></Popover.Root>}</AnimatePresence>;
}

// Presence owns retirement so CDS rerenders cannot restore an exiting card's
// active ID or focusability while another selection opens.
const SelectionPopupFrame=React.forwardRef(function SelectionPopupFrame({id,...props},ref) {
  const present=useIsPresent();
  return <motion.section {...props} ref={ref} id={present?id:undefined} inert={!present||undefined} data-selection-closing={!present||undefined}/>;
});

function usePopupElement(id) {
  const ref=useRef(null);
  const attach=useMemo(()=>{let element=null;return node=>{if(node){element=node;ref.current=node;}else if(ref.current===element)ref.current=null;};},[id]);
  return [ref,attach];
}

// One persistent mark travels between the two slots. Its containing block is
// the popover, so the answer scroller cannot clip the trip through the header.
function SelectionMark({running,reduced,panel,header,tail,revision}) {
  const [position,setPosition]=useState(null);
  useLayoutEffect(()=>{
    const root=panel.current,target=running?tail.current:header.current;
    if(!root||!target)return;
    const measure=()=>{
      if(!root.isConnected||!target.isConnected||!root.offsetWidth||!root.offsetHeight)return;
      const r=target.getBoundingClientRect(),p=root.getBoundingClientRect(),sx=p.width/root.offsetWidth,sy=p.height/root.offsetHeight;
      if(!(sx>0&&sy>0))return;
      const pane=root.querySelector('.selection-card-answer')?.getBoundingClientRect();
      const next={x:(r.left-p.left)/sx,y:(r.top-p.top)/sy,visible:!running||!pane||r.bottom>pane.top&&r.top<pane.bottom,running};
      setPosition(old=>old&&Math.abs(old.x-next.x)<.1&&Math.abs(old.y-next.y)<.1&&old.visible===next.visible&&old.running===running?old:{...next,travel:Boolean(old&&old.running!==running)});
    };
    measure();const observer=new ResizeObserver(measure);observer.observe(root);observer.observe(target);
    const prose=root.querySelector('.selection-answer-markdown');if(prose)observer.observe(prose);
    root.addEventListener('scroll',measure,true);
    return()=>{observer.disconnect();root.removeEventListener('scroll',measure,true);};
  },[running,revision,panel,header,tail]);
  // Animate the state change; ordinary token growth follows the text directly.
  const transition={type:'tween',duration:reduced||!position?.travel?0:.32,ease:[.22,1,.36,1]};
  return position&&<motion.span className="selection-floating-mark" data-selection-mark={running?'answer':'header'} aria-hidden="true" initial={false} animate={{x:position.x,y:position.y,opacity:position.visible?1:0}} transition={{x:transition,y:transition,opacity:{duration:reduced?0:.08}}}><Spark size={16} reduced={reduced} mode={running&&!reduced?'spark':'settled'}/></motion.span>;
}
