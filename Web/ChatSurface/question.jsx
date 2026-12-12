import React,{useMemo} from 'react';
import {AskUserQuestion} from '@reference/question';
import {ui} from './localization.mjs';

const skipped='[No preference]';
export function Question({item,pending,answers,onAction}){
 const input=useMemo(()=>{
  const raw=item.input?.questions||[];
  const questions=raw.map(q=>{
   const options=(q.options||q.choices||[]).map(option=>typeof option==='string'?{label:option}:option);
   const live=pending?.message===q.question;
   return {...q,question:q.question,multiSelect:live?pending.multiple:Boolean(q.multiSelect||q.multi_select||q.multiple),options:live?pending.choices.map((label,index)=>({...options.find(option=>option.label===label)||options[index]||{},label})):options};
  });
  if(pending&&!questions.some(q=>q.question===pending.message))questions.push({question:pending.message,multiSelect:pending.multiple,options:pending.choices.map(label=>({label}))});
  return {questions};
 },[item.input,pending]);
 const recorded=answers||item.input?.answers;
 const persisted=recorded&&Object.keys(recorded).length?{answers:recorded}:undefined;
 // A tool start precedes elicitation/create. Mounting an empty persisted form
 // here latched the original component into submitted mode before the request
 // arrived. Live forms now have one owner in the composer dock.
 if(pending||item.pending||!persisted||!input.questions.length)return null;
 const submit=pending?(responses)=>{
  const replies=input.questions.map(q=>({question:q.question,answer:responses[q.question]===skipped?null:responses[q.question]??null}));
  onAction('answers',item.id,{replies});
 }:undefined;
 return <section aria-label={ui('回答问题')} onKeyDownCapture={event=>{if(event.nativeEvent.isComposing)event.stopPropagation();}}><AskUserQuestion key={item.id} input={input} persistedAnswers={persisted} onAnswersSubmit={submit}/></section>;
}
