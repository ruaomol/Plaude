import React,{useEffect,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {isQuestionFilled,useQuestionDeck} from './question-state.jsx';
import {cl as Button,Hl as Icon} from '@reference/sidebar-ui';
import {parseNumericValue,parseOptionLabel,questionInput,questionReplies} from './question-model.mjs';
import {ui} from './localization.mjs';
import {BotAvatar} from './bot-avatar.jsx';
import {useMorph} from '@bot/motion';

function EyeGlyph({off=false}){
 return <svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
  <path d="M1.5 8s2.4-4 6.5-4 6.5 4 6.5 4-2.4 4-6.5 4-6.5-4-6.5-4Z"/>
  <circle cx="8" cy="8" r="2"/>
  {off&&<path d="M2.5 2.5 13.5 13.5"/>}
 </svg>;
}

function StepGlyph({plus=false}){
 return <svg width="13" height="13" viewBox="0 0 14 14" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" aria-hidden="true">
  <path d="M3 7h8"/>{plus&&<path d="M7 3v8"/>}
 </svg>;
}

function autoResize(node,maxPx=140){
 if(!node)return;
 node.style.height='auto';
 node.style.height=Math.min(maxPx,Math.max(38,node.scrollHeight))+'px';
}

function clampStep(current,delta,min,max,step=1,integer=false){
 const base=Number.isFinite(current)?current:(min??0);
 let next=base+delta*step;
 if(min!==undefined)next=Math.max(min,next);
 if(max!==undefined)next=Math.min(max,next);
 return integer?Math.round(next):Number(next.toFixed(6));
}

function NumericControl({value,onChange,kind='number',min,max,step,unit='',placeholder='',disabled=false,inputRef}){
 const hasRange=min!==undefined&&max!==undefined&&max>min;
 const effectiveStep=step||(kind==='integer'?1:hasRange&&max-min<=10?0.1:1);
 const parsed=parseNumericValue(value,kind,min,max);
 const sliderValue=parsed.valid?parsed.value:(min??0);
 const ratio=hasRange?Math.max(0,Math.min(100,((sliderValue-min)/(max-min))*100)):0;
 const bump=delta=>onChange(String(clampStep(parsed.valid?parsed.value:NaN,delta,min,max,effectiveStep,kind==='integer')));
 return <div className="question-dock-numeric">
  {hasRange&&<div className="question-dock-slider-wrap">
   <div className="question-dock-slider-head">
    <span className="question-dock-slider-bound">{min}{unit}</span>
    <span className="question-dock-slider-readout">{parsed.valid?`${parsed.value}${unit}`:'—'}</span>
    <span className="question-dock-slider-bound">{max}{unit}</span>
   </div>
   <input type="range" className="question-dock-slider" min={min} max={max} step={effectiveStep} value={sliderValue} disabled={disabled}
    style={{'--qd-fill':ratio+'%'}} aria-label={ui('拖动选择数值')} onChange={event=>onChange(event.target.value)}/>
  </div>}
  <div className="question-dock-stepper">
   <button type="button" className="question-dock-step-btn" disabled={disabled||(min!==undefined&&parsed.valid&&parsed.value<=min)} aria-label={ui('减少数值')} onClick={()=>bump(-1)}><StepGlyph/></button>
   <div className="question-dock-stepper-field">
    <input ref={inputRef} type="text" inputMode={kind==='integer'?'numeric':'decimal'} value={value} disabled={disabled}
     placeholder={placeholder||(hasRange?`${min} – ${max}`:ui('输入数值'))}
     aria-label={ui('输入数值')} onChange={event=>onChange(event.target.value)}/>
    {unit&&<span className="question-dock-unit">{unit}</span>}
   </div>
   <button type="button" className="question-dock-step-btn" disabled={disabled||(max!==undefined&&parsed.valid&&parsed.value>=max)} aria-label={ui('增加数值')} onClick={()=>bump(1)}><StepGlyph plus/></button>
  </div>
  {value.trim()&&!parsed.valid&&<p className="question-dock-hint is-error" role="alert">
   {parsed.error==='integer'?ui('请输入整数'):parsed.error==='min'?ui('数值不能小于 {value}',{value:min}):parsed.error==='max'?ui('数值不能大于 {value}',{value:max}):ui('请输入有效数值')}
  </p>}
 </div>;
}

function BooleanControl({value,onChange,disabled=false,autoAdvance=false}){
 return <div className="question-dock-boolean" role="radiogroup" aria-label={ui('是或否')}>
  {[[true,ui('是')],[false,ui('否')]].map(([choice,label])=>{
   const active=value===choice;
   return <button type="button" key={String(choice)} role="radio" aria-checked={active} disabled={disabled}
    className={'question-dock-bool-btn '+(active?'is-selected':'')}
    onClick={()=>onChange(choice,autoAdvance)}>
    <span className="question-dock-bool-dot" aria-hidden="true">{active&&<Icon name="Check" size="xs"/>}</span>
    <span>{label}</span>
   </button>;
  })}
 </div>;
}

function SecretControl({value,onChange,placeholder='',disabled=false,inputRef}){
 const [revealed,setRevealed]=useState(false);
 return <div className="question-dock-secret-wrap">
  <div className="question-dock-input-shell">
   <input ref={inputRef} type={revealed?'text':'password'} autoComplete="off" spellCheck={false}
    value={value} disabled={disabled} placeholder={placeholder||ui('输入私密内容')}
    aria-label={ui('输入私密内容')} onChange={event=>onChange(event.target.value)}/>
   <button type="button" className="question-dock-eye" disabled={disabled} aria-pressed={revealed}
    aria-label={ui(revealed?'隐藏内容':'显示内容')} onClick={()=>setRevealed(v=>!v)}>
    <EyeGlyph off={revealed}/>
   </button>
  </div>
  <span className="question-dock-hint">{ui('安全输入 · 内容仅用于本次回答')}</span>
 </div>;
}

function DirectTextControl({value,onChange,placeholder='',multiline=false,disabled=false,inputRef}){
 useLayoutEffect(()=>{autoResize(inputRef?.current,multiline?168:116);},[value,multiline,inputRef]);
 return <div className="question-dock-direct-text">
  <textarea ref={inputRef} rows={multiline?3:1} value={value} disabled={disabled}
   placeholder={placeholder||ui('填写自己的答案')} aria-label={ui('填写自己的答案')}
   onChange={event=>{onChange(event.target.value);autoResize(event.target,multiline?168:116);}}/>
  <span className="question-dock-hint">{multiline?ui('⌘↵ 提交 · ↵ 换行'):ui('↵ 提交 · ⇧↵ 换行')}</span>
 </div>;
}

function DateControl({kind='date',value,onChange,disabled=false,inputRef}){
 const type=kind==='time'?'time':kind==='datetime'?'datetime-local':'date';
 return <div className="question-dock-input-shell is-date">
  <input ref={inputRef} type={type} value={value} disabled={disabled} aria-label={ui('选择日期或时间')} onChange={event=>onChange(event.target.value)}/>
 </div>;
}

function FormFieldRow({field,value,onChange,disabled}){
 const [revealed,setRevealed]=useState(false);
 const [customOpen,setCustomOpen]=useState(false);
 const [customText,setCustomText]=useState('');
 const labelText=field.label||field.name;
 return <div className="question-dock-form-field">
  <div className="question-dock-form-label">
   <span>{labelText}</span>
   {field.required&&<span className="question-dock-required" aria-hidden="true">*</span>}
  </div>
  {field.description&&<p className="question-dock-form-desc">{field.description}</p>}
  {field.kind==='boolean'?<BooleanControl value={value} onChange={next=>onChange(next)} disabled={disabled}/>
   :(field.kind==='number'||field.kind==='integer')?<NumericControl value={String(value??'')} onChange={onChange} kind={field.kind} min={field.minimum} max={field.maximum} step={field.step} unit={field.unit} placeholder={field.placeholder} disabled={disabled}/>
   :(field.kind==='date'||field.kind==='time'||field.kind==='datetime')?<DateControl kind={field.kind} value={String(value??'')} onChange={onChange} disabled={disabled}/>
   :field.kind==='secret'?<div className="question-dock-input-shell">
    <input type={revealed?'text':'password'} autoComplete="off" spellCheck={false} value={String(value??'')} disabled={disabled}
     placeholder={field.placeholder||ui('输入私密内容')} aria-label={labelText} onChange={event=>onChange(event.target.value)}/>
    <button type="button" className="question-dock-eye" disabled={disabled} aria-pressed={revealed}
     aria-label={ui(revealed?'隐藏内容':'显示内容')} onClick={()=>setRevealed(v=>!v)}><EyeGlyph off={revealed}/></button>
   </div>
   :(field.kind==='single'||field.kind==='multi')&&field.options?.length?<div className="question-dock-form-choices">
    <div className="question-dock-chip-row">
     {field.options.map(option=>{
      const parsed=parseOptionLabel(option.label);
      const selected=field.kind==='multi'?Array.isArray(value)&&value.includes(option.label):value===option.label;
      return <button type="button" key={option.label} aria-pressed={selected} disabled={disabled}
       className={'question-dock-chip '+(selected?'is-selected':'')}
       onClick={()=>{
        if(field.kind==='multi'){
         const prev=Array.isArray(value)?value:[];
         onChange(prev.includes(option.label)?prev.filter(v=>v!==option.label):[...prev,option.label]);
        }else{setCustomOpen(false);onChange(option.label);}
       }}>
       <span>{parsed.text}</span>
       {parsed.recommended&&<em className="question-dock-rec">{ui('推荐')}</em>}
      </button>;
     })}
     {field.allowCustom&&<button type="button" aria-pressed={customOpen} disabled={disabled}
      className={'question-dock-chip is-custom '+(customOpen?'is-selected':'')}
      onClick={()=>setCustomOpen(v=>!v)}>{ui('其他')}</button>}
    </div>
    {customOpen&&<input type="text" className="question-dock-form-inline-input" disabled={disabled}
     placeholder={field.placeholder||ui('填写自己的答案')}
     value={field.kind==='multi'?customText:(!field.options.some(o=>o.label===value)?String(value??''):'')}
     onChange={event=>{
      const next=event.target.value;
      setCustomText(next);
      if(field.kind==='multi'){
       const preset=new Set(field.options.map(o=>o.label));
       const kept=(Array.isArray(value)?value:[]).filter(v=>preset.has(v));
       onChange(next.trim()?[...kept,next.trim()]:kept);
      }else onChange(next);
     }}/>}
   </div>
   :field.kind==='textarea'?<textarea className="question-dock-form-textarea" rows={3} value={String(value??'')} disabled={disabled}
    placeholder={field.placeholder||ui('请输入内容')} aria-label={labelText} onChange={event=>onChange(event.target.value)}/>
   :<div className="question-dock-input-shell">
    <input type="text" value={String(value??'')} disabled={disabled}
     placeholder={field.placeholder||ui('请输入内容')} aria-label={labelText} onChange={event=>onChange(event.target.value)}/>
   </div>}
 </div>;
}

// Composer presentation: unified multi-type interactive question deck adapted
// seamlessly to Claude Chat, Claude Code, Codex, Antigravity and Bot styles.
export function QuestionDock({snapshot,onSubmit,onHeight,onDraft}){
 const form=snapshot.question,root=useRef(null);
 const surfaceStyle=snapshot.surfaceStyle||(snapshot.presentation==='bot'?'bot':'claude');
 const provider=snapshot.provider||form?.provider||'pi';
 useLayoutEffect(()=>{
  const node=root.current;if(!node)return;
  const measure=()=>onHeight(Math.ceil(node.getBoundingClientRect().height));
  measure();const observer=new ResizeObserver(measure);observer.observe(node);return()=>observer.disconnect();
 },[form?.itemID,surfaceStyle,onHeight]);
 return <div ref={root} data-surface-style={surfaceStyle} data-provider={provider}
  className={'question-dock-host '+(surfaceStyle==='bot'?'question-dock-bot ':'')+'question-dock-style-'+surfaceStyle}>
  {form&&<QuestionForm key={form.sessionID+':'+form.itemID} form={form} maxHeight={snapshot.maxOptionsHeight||360}
   bot={snapshot.bot} surfaceStyle={surfaceStyle} reduced={!!snapshot.reducedMotion} onSubmit={onSubmit} onDraft={onDraft}/>}
 </div>;
}

function QuestionForm({form,maxHeight,bot,surfaceStyle='claude',reduced=false,onSubmit,onDraft}){
 const input=useMemo(()=>questionInput(form.input,form.pending),[form.input,form.pending]);
 const [error,setError]=useState(''),[sending,setSending]=useState(false),confirmed=useRef(null),submitted=useRef(false);
 const send=async replies=>{
  if(submitted.current)return;
  submitted.current=true;setSending(true);setError('');confirmed.current=replies;
  try{await onSubmit(form,replies);}catch(err){submitted.current=false;setSending(false);setError(err.message);}
 };
 const state=useQuestionDeck({input,draft:form.draft,onDraft:draft=>onDraft?.(form,draft),onAnswersSubmit:responses=>send(questionReplies(input,responses))});
 const q=input.questions[state.currentQuestionIndex];
 const kind=q?.inputKind||(q?.options?.length?(q.multiSelect?'multi':'single'):'text');
 const isChoiceKind=kind==='single'||kind==='multi';
 const other=isChoiceKind&&state.selectedIndices.has(-1);
 const multiple=kind==='multi'||Boolean(q?.multiSelect);
 const disabledMorph=useRef(null);
 useMorph(bot&&!reduced?state.containerRef:disabledMorph,state.currentQuestionIndex+'|'+state.showSubmitted+'|'+other+'|'+kind);
 useEffect(()=>{
  if(!q||isChoiceKind||kind==='boolean'||kind==='form')return;
  requestAnimationFrame(()=>state.otherInputRef.current?.focus({preventScroll:true}));
 },[q?.question,kind,isChoiceKind]);
 useEffect(()=>{
  if(state.highlightedIndex==null||!isChoiceKind)return;
  const options=state.containerRef.current?.querySelector('.question-dock-options');
  const target=state.highlightedIndex===-1?options?.lastElementChild:options?.children[state.highlightedIndex];
  target?.scrollIntoView({block:'nearest'});
 },[state.highlightedIndex,state.currentQuestionIndex,isChoiceKind]);
 useLayoutEffect(()=>{
  if(other)autoResize(state.otherInputRef.current,120);
 },[other,state.otherText]);
 if(!q)return null;
 const currentAnswer={selected:[...state.selectedIndices],other:state.otherText,numeric:state.numericText,boolValue:state.boolValue,formValues:state.formValues,skipped:false};
 const ready=isQuestionFilled(currentAnswer,q);
 const controls=!isChoiceKind||multiple||other;
 const dismiss=()=>send(input.questions.map(item=>({question:item.question,answer:null})));
 return <section ref={state.containerRef} tabIndex={0} aria-label={ui('回答问题')} className="question-dock" data-input-kind={kind} aria-busy={sending} onKeyDown={event=>{
  if(event.nativeEvent.isComposing||event.nativeEvent.keyCode===229)return;
  if(event.key==='Escape'){event.preventDefault();event.stopPropagation();dismiss();return;}
  if(sending||state.showSubmitted)return;
  if(isChoiceKind&&!event.target.matches('input,textarea,select')&&/^[1-9]$/.test(event.key)){
   const index=Number(event.key)-1,maxIndex=q.allowCustom!==false?q.options.length:q.options.length-1;
   if(index<=maxIndex){event.preventDefault();event.stopPropagation();state.handleOptionClick(index===q.options.length?-1:index);return;}
  }
  if(kind==='boolean'&&!event.target.matches('input,textarea')){
   if(['ArrowLeft','y','Y'].includes(event.key)){event.preventDefault();state.setBoolValue(true,false);return;}
   if(['ArrowRight','n','N'].includes(event.key)){event.preventDefault();state.setBoolValue(false,false);return;}
  }
  if(other&&!state.otherText.trim()&&event.key==='Enter'){event.preventDefault();return;}
  state.handleKeyDown(event);
 }}>
  <div className="question-dock-inner">
   <header className="question-dock-header">
    {bot&&<BotAvatar className="question-bot-avatar" shape={bot.avatarShape} state="approval" reduced={reduced} enter={false}/>}
    {!bot&&surfaceStyle==='antigravity'&&<span className="question-dock-ag-dot" aria-hidden="true"/>}
    <div className="question-dock-heading">
     {q.header&&<span className="question-dock-chip-badge">{q.header}</span>}
     <span className="question-dock-title">{q.question}</span>
     {q.description&&<p className="question-dock-subtitle">{q.description}</p>}
    </div>
    <nav aria-label={ui('切换问题')}>
     {input.questions.length>1&&<><Button variant="ghost" size="xs" iconOnly icon={<Icon name="CaretLeft" size="sm"/>} aria-label={ui('上一题')} disabled={sending||state.currentQuestionIndex===0||state.showSubmitted} onClick={state.handleBack}/><span className="question-dock-count">{state.currentQuestionIndex+1} / {input.questions.length}</span><Button variant="ghost" size="xs" iconOnly icon={<Icon name="CaretRight" size="sm"/>} aria-label={ui('下一题')} disabled={sending||!ready||state.currentQuestionIndex===input.questions.length-1||state.showSubmitted} onClick={state.handleSubmit}/></>}
     <Button variant="ghost" size="xs" iconOnly icon={<Icon name="X" size="sm"/>} aria-label={ui('关闭提问')} disabled={sending} onClick={dismiss}/>
    </nav>
   </header>
   {state.showSubmitted?<div className="question-dock-submitting" role="status">{error||ui('正在提交回答…')}{error&&<Button variant="secondary" size="sm" onClick={()=>send(confirmed.current)}>{ui('重试')}</Button>}</div>:<>
    <div className="question-dock-options" style={{maxHeight}}>
     {isChoiceKind&&<>
      {q.options.map((option,index)=>{
       const parsed=parseOptionLabel(option.label);
       const selected=state.selectedIndices.has(index);
       return <button type="button" key={option.label+index} className={'question-dock-option '+(selected?'is-selected ':'')+(state.highlightedIndex===index?'is-highlighted':'')} aria-pressed={selected} disabled={sending} onClick={()=>state.handleOptionClick(index)}>
        <span className={multiple?'question-dock-checkbox':'question-dock-number'} aria-hidden="true">{multiple?(selected&&<Icon name="Check" size="xs"/>):index+1}</span>
        <span className="question-dock-option-text">
         <span className="question-dock-option-row"><span>{parsed.text}</span>{parsed.recommended&&<em className="question-dock-rec">{ui('推荐')}</em>}</span>
         {option.description&&<small>{option.description}</small>}
        </span>
       </button>;
      })}
      {q.allowCustom!==false&&<div className={'question-dock-other '+(other?'is-selected':'')}>
       <button type="button" aria-pressed={other} disabled={sending} onClick={()=>state.handleOptionClick(-1)}>
        <span className={multiple?'question-dock-checkbox':'question-dock-number'} aria-hidden="true">{multiple?(other&&<Icon name="Check" size="xs"/>):<Icon name="Edit" size="sm"/>}</span>
        <span>{ui('其他')}</span>
        {!other&&<small className="question-dock-other-cue">{ui('自定义填写')}</small>}
       </button>
       {other&&<textarea ref={state.otherInputRef} value={state.otherText} rows={1} aria-label={ui('填写自己的答案')} placeholder={q.placeholder||ui('填写自己的答案')} onChange={event=>{state.setOtherText(event.target.value);autoResize(event.target,120);}} disabled={sending}/>}
      </div>}
     </>}
     {(kind==='text'||kind==='textarea')&&<DirectTextControl inputRef={state.otherInputRef} value={state.otherText} onChange={state.setOtherText} placeholder={q.placeholder} multiline={kind==='textarea'||q.multiline} disabled={sending}/>}
     {kind==='secret'&&<SecretControl inputRef={state.otherInputRef} value={state.otherText} onChange={state.setOtherText} placeholder={q.placeholder} disabled={sending}/>}
     {(kind==='number'||kind==='integer')&&<NumericControl inputRef={state.otherInputRef} value={state.numericText} onChange={state.setNumericText} kind={kind} min={q.minimum} max={q.maximum} step={q.step} unit={q.unit} placeholder={q.placeholder} disabled={sending}/>}
     {kind==='boolean'&&<BooleanControl value={state.boolValue} onChange={(val,adv)=>state.setBoolValue(val,adv)} disabled={sending} autoAdvance={input.questions.length===1?false:false}/>}
     {(kind==='date'||kind==='time'||kind==='datetime')&&<DateControl inputRef={state.otherInputRef} kind={kind} value={state.otherText} onChange={state.setOtherText} disabled={sending}/>}
     {kind==='form'&&<div className="question-dock-form-list">
      {(q.fields||[]).map(field=><FormFieldRow key={field.name} field={field} value={state.formValues[field.name]} onChange={val=>state.setFormField(field.name,val)} disabled={sending}/>)}
     </div>}
    </div>
    <footer className={'question-dock-footer '+(!controls?'is-simple':'')}>
     {multiple&&<span>{ui('已选择 {count} 项',{count:state.selectedIndices.size})}</span>}
     {kind==='form'&&<span>{ui('共 {count} 项表单',{count:(q.fields||[]).length})}</span>}
     <span className="question-dock-footer-actions">
      <Button variant="secondary" size="sm" disabled={sending} onClick={state.handleSkip}>{ui('跳过')}</Button>
      {controls&&<Button variant="primary" size="sm" iconOnly icon={<Icon name="ArrowUp" size="sm"/>} aria-label={ui(state.currentQuestionIndex===input.questions.length-1?'提交回答':'下一题')} disabled={!ready||sending} onClick={state.handleSubmit}/>}
     </span>
    </footer>
   </>}
  </div>
 </section>;
}
