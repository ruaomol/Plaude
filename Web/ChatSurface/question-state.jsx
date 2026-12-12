import {useEffect,useRef,useState} from 'react';
import {parseNumericValue} from './question-model.mjs';

function defaultNumericText(field){
 if(typeof field.defaultValue==='number'&&Number.isFinite(field.defaultValue))return String(field.defaultValue);
 if(field.minimum!==undefined&&field.maximum!==undefined){
  const mid=field.minimum+(field.maximum-field.minimum)/2;
  if(field.inputKind==='integer'||field.kind==='integer')return String(Math.round(mid));
  if(field.step){const steps=Math.round((mid-field.minimum)/field.step);return String(Number((field.minimum+steps*field.step).toFixed(6)));}
  return String(Number(mid.toFixed(2)));
 }
 return '';
}

function initialFormValues(fields=[],saved){
 const out={};
 for(const field of fields){
  const prior=saved&&typeof saved==='object'?saved[field.name]:undefined;
  if(prior!==undefined){out[field.name]=prior;continue;}
  if(field.kind==='boolean')out[field.name]=typeof field.defaultValue==='boolean'?field.defaultValue:null;
  else if(field.kind==='number'||field.kind==='integer')out[field.name]=defaultNumericText(field);
  else if(field.kind==='multi')out[field.name]=Array.isArray(field.defaultValue)?field.defaultValue:[];
  else out[field.name]=typeof field.defaultValue==='string'?field.defaultValue:'';
 }
 return out;
}

function fieldFilled(field,raw){
 if(field.kind==='boolean')return typeof raw==='boolean'||!field.required;
 if(field.kind==='number'||field.kind==='integer'){
  const text=String(raw??'').trim();
  if(!text)return !field.required;
  return parseNumericValue(text,field.kind,field.minimum,field.maximum).valid;
 }
 if(field.kind==='multi'){
  const list=Array.isArray(raw)?raw.filter(v=>typeof v==='string'&&v.trim()):[];
  return list.length>0||!field.required;
 }
 const text=String(raw??'').trim();
 return Boolean(text)||!field.required;
}

function serializeFormValues(fields=[],values={}){
 const result={};
 for(const field of fields){
  const raw=values[field.name];
  if(field.kind==='boolean'){
   if(typeof raw==='boolean')result[field.name]=raw;
  }else if(field.kind==='number'||field.kind==='integer'){
   const parsed=parseNumericValue(raw,field.kind,field.minimum,field.maximum);
   if(parsed.valid)result[field.name]=parsed.value;
  }else if(field.kind==='multi'){
   const list=Array.isArray(raw)?raw.map(v=>String(v).trim()).filter(Boolean):[];
   if(list.length)result[field.name]=list;
  }else{
   const text=String(raw??'').trim();
   if(text)result[field.name]=text;
  }
 }
 return result;
}

function initialEntry(q,saved){
 const kind=q.inputKind||(q.options.length?(q.multiSelect?'multi':'single'):'text');
 const defaultText=typeof q.defaultValue==='string'?q.defaultValue:'';
 return {
  selected:Array.isArray(saved?.selected)?saved.selected.filter(n=>Number.isInteger(n)&&n>=-1&&n<q.options.length):[],
  other:typeof saved?.other==='string'?saved.other:(kind==='text'||kind==='textarea'||kind==='secret'||kind==='date'||kind==='time'||kind==='datetime'?defaultText:''),
  numeric:typeof saved?.numeric==='string'?saved.numeric:(kind==='number'||kind==='integer'?defaultNumericText(q):''),
  boolValue:typeof saved?.boolValue==='boolean'?saved.boolValue:(kind==='boolean'&&typeof q.defaultValue==='boolean'?q.defaultValue:null),
  formValues:kind==='form'?initialFormValues(q.fields||[],saved?.formValues):{},
  skipped:saved?.skipped===true
 };
}

export function isQuestionFilled(answer,q){
 if(!answer||!q)return false;
 if(answer.skipped)return true;
 const kind=q.inputKind||(q.options.length?(q.multiSelect?'multi':'single'):'text');
 if(kind==='single'||kind==='multi'){
  return answer.selected.length>0&&(!answer.selected.includes(-1)||Boolean(answer.other.trim()));
 }
 if(kind==='number'||kind==='integer'){
  return parseNumericValue(answer.numeric,kind,q.minimum,q.maximum).valid;
 }
 if(kind==='boolean')return typeof answer.boolValue==='boolean';
 if(kind==='form')return (q.fields||[]).every(field=>fieldFilled(field,answer.formValues?.[field.name]));
 return Boolean(answer.other.trim());
}

export function serializeQuestionAnswer(answer,q){
 if(!answer||answer.skipped)return null;
 const kind=q.inputKind||(q.options.length?(q.multiSelect?'multi':'single'):'text');
 if(kind==='single'||kind==='multi'){
  const values=[...answer.selected].sort((a,b)=>a-b).map(n=>n===-1?answer.other.trim():q.options[n].label).filter(Boolean);
  if(!values.length)return null;
  return q.multiSelect?values:values[0];
 }
 if(kind==='number'||kind==='integer'){
  const parsed=parseNumericValue(answer.numeric,kind,q.minimum,q.maximum);
  return parsed.valid?parsed.value:null;
 }
 if(kind==='boolean')return typeof answer.boolValue==='boolean'?answer.boolValue:null;
 if(kind==='form')return serializeFormValues(q.fields||[],answer.formValues);
 const text=answer.other.trim();
 return text||null;
}

// Retains an answer per page across choice lists, custom inputs, direct text,
// secrets, numeric sliders, boolean switches, dates and multi-field forms.
export function useQuestionDeck({input,draft,onDraft,onAnswersSubmit}){
 const initial=()=>input.questions.map((q,index)=>initialEntry(q,draft?.answers?.[index]));
 const [answers,setAnswers]=useState(initial),[page,setPage]=useState(()=>Math.min(input.questions.length-1,Math.max(0,draft?.page||0))),[highlighted,setHighlighted]=useState(null),[submitted,setSubmitted]=useState(false);
 const live=useRef(answers),containerRef=useRef(null),otherInputRef=useRef(null);live.current=answers;
 const update=next=>{live.current=next;setAnswers(next);};
 const commit=(next,index=page)=>{
  const missing=input.questions.findIndex((q,i)=>!isQuestionFilled(next[i],q));
  if(index<input.questions.length-1){setPage(index+1);setHighlighted(null);return;}
  if(missing>=0){setPage(missing);return;}
  setSubmitted(true);
  onAnswersSubmit(Object.fromEntries(input.questions.map((q,i)=>[q.question,serializeQuestionAnswer(next[i],q)])));
 };
 const select=index=>{
  const q=input.questions[page],next=[...live.current],old=next[page];
  if(!q||submitted)return;
  const selected=q.multiSelect?(old.selected.includes(index)?old.selected.filter(n=>n!==index):[...old.selected,index]):[index];
  next[page]={...old,selected,skipped:false};update(next);setHighlighted(index);
  if(index===-1){requestAnimationFrame(()=>otherInputRef.current?.focus());return;}
  if(!q.multiSelect)commit(next);
 };
 const other=value=>{
  const next=[...live.current],old=next[page],q=input.questions[page];
  const selected=(q?.options?.length&&value.trim()&&!old.selected.includes(-1))?(q.multiSelect?[...old.selected,-1]:[-1]):old.selected;
  next[page]={...old,selected,other:value,skipped:false};update(next);
 };
 const setNumeric=value=>{
  const next=[...live.current];next[page]={...next[page],numeric:String(value),skipped:false};update(next);
 };
 const setBool=(value,autoAdvance=false)=>{
  const next=[...live.current];next[page]={...next[page],boolValue:Boolean(value),skipped:false};update(next);
  if(autoAdvance)commit(next);
 };
 const setFormField=(name,value)=>{
  const next=[...live.current],old=next[page];
  next[page]={...old,formValues:{...(old.formValues||{}),[name]:value},skipped:false};update(next);
 };
 useEffect(()=>{onDraft?.({answers,page});},[answers,page]);
 const current=answers[page]||initialEntry(input.questions[page]||{options:[]});
 return {
  containerRef,otherInputRef,currentQuestionIndex:page,
  selectedIndices:new Set(current.selected),highlightedIndex:highlighted,
  otherText:current.other,numericText:current.numeric,boolValue:current.boolValue,formValues:current.formValues||{},
  showSubmitted:submitted,
  setOtherText:other,setNumericText:setNumeric,setBoolValue:setBool,setFormField,
  handleOptionClick:select,
  handleSubmit:()=>{if(isQuestionFilled(live.current[page],input.questions[page]))commit(live.current);},
  handleSkip:()=>{const next=[...live.current];next[page]={...initialEntry(input.questions[page]||{options:[]}),selected:[],other:'',skipped:true};update(next);commit(next);},
  handleBack:()=>{setPage(Math.max(0,page-1));setHighlighted(null);},
  handleKeyDown:event=>{
   if(event.target.matches('button,a,select')||event.nativeEvent.isComposing)return;
   const q=input.questions[page];if(!q)return;
   const kind=q.inputKind||(q.options.length?(q.multiSelect?'multi':'single'):'text');
   const isOptionKind=kind==='single'||kind==='multi';
   if(isOptionKind&&!event.target.matches('textarea,input')&&['ArrowDown','ArrowUp'].includes(event.key)){
    event.preventDefault();
    const extra=q.allowCustom!==false?1:0,count=q.options.length+extra;
    if(!count)return;
    const cur=highlighted===-1?q.options.length:highlighted;
    const index=cur==null?(event.key==='ArrowDown'?0:count-1):(cur+(event.key==='ArrowDown'?1:-1)+count)%count;
    setHighlighted(extra&&index===q.options.length?-1:index);return;
   }
   if(event.key==='Enter'&&!event.shiftKey){
    if(event.target.matches('textarea')){
     const singleLine=!q.multiline&&kind!=='textarea'&&kind!=='form';
     if((event.metaKey||event.ctrlKey||singleLine)&&isQuestionFilled(live.current[page],q)){
      event.preventDefault();commit(live.current);
     }
     return;
    }
    if(event.target.matches('input')){
     if(kind!=='form'||event.metaKey||event.ctrlKey){
      if(isQuestionFilled(live.current[page],q)){event.preventDefault();commit(live.current);}
     }
     return;
    }
    event.preventDefault();
    if((event.metaKey||event.ctrlKey)&&isQuestionFilled(live.current[page],q))commit(live.current);
    else if(isOptionKind&&highlighted!=null)select(highlighted);
   }
  }
 };
}
