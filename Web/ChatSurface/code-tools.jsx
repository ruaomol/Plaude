import React,{useState} from 'react';
import {t as TurnStatus} from '@reference/code-status';
import {Provider,LabelsContext} from '@decision/ui';
import {ToolSections} from './tool-code.jsx';
import {Markdown} from './markdown.jsx';
import {toolDetailSections,activitySummaryData} from './model.mjs';
import {Nr as toolCategorySummary} from '@reference/tool-summary';
import {ui,formatInterfaceMessage,getIntl,resolveCDSLabel,getInterfaceLocale} from './localization.mjs';

const stateOf=item=>item.pending?'busy':item.status==='failed'?'failed':'done';
function labelOf(item){
  if(item.kind==='thought')return formatInterfaceMessage({defaultMessage:'Thought process'});
  if(item.skill)return formatInterfaceMessage({defaultMessage:'Read skill'});
  const labels={web_search:['Searching web','Searched web'],web_extract:['Fetching','Fetched'],read_file:['Reading','Read'],write_file:['Creating','Created'],patch:['Editing','Edited'],terminal:['Bash','Bash'],process:['Bash','Bash'],execute_code:['Running code','Ran code'],search_files:['Searching files','Searched files']};
  return formatInterfaceMessage({defaultMessage:labels[item.toolName]?.[item.pending?0:1]||item.label||item.toolName});
}
export function CodeToolStep({item,verbose=false}){
  const [open,setOpen]=useState(false),thought=item.kind==='thought';
  return renderStep(item,verbose||open,setOpen);
}
function renderStep(item,open,onOpenChange){
  const thought=item.kind==='thought';
  const detail=thought?null:toolDetailSections(item,item.toolName==='execute_code'?'code':['terminal','process'].includes(item.toolName)?'bash':'tool');
  return <TurnStatus.Step key={item.id} state={stateOf(item)} label={labelOf(item)} meta={item.subject||item.command||undefined} open={open} onOpenChange={onOpenChange}>
    {thought?()=> <Markdown text={item.text} dialect="thought"/>:detail?.length?()=> <ToolSections sections={detail}/>:undefined}
  </TurnStatus.Step>;
}
export function CodeToolGroup({items,verbose=false,locale}){
  const [opened,setOpened]=useState({});
  const summary=activitySummaryData(items),intl=getIntl(locale);
  const caption=summary.groups.map(({category,count})=>toolCategorySummary(intl,category,count)||intl.formatMessage({defaultMessage:'Used {count} tools'},{count})).join(', ');
  const state=items.some(item=>item.pending)?'busy':items.some(item=>item.status==='failed')?'failed':'done';
  const labels=(key,fallback,values)=>resolveCDSLabel(key,fallback,values,getInterfaceLocale());
  return <div className="code-tool-surface" data-code-tool-group=""><Provider><LabelsContext.Provider value={labels}>
    {items.length===1?<CodeToolStep item={items[0]} verbose={verbose}/>:<TurnStatus state={state} label={caption} defaultOpen stepCount={items.length} mergeBusyStep={false}>
      {items.map(item=>renderStep(item,verbose||Boolean(opened[item.id]),open=>setOpened(previous=>({...previous,[item.id]:open}))))}
    </TurnStatus>}
  </LabelsContext.Provider></Provider></div>;
}
export function CodeTaskWidget({data}){
  const tasks=data.items||[],done=tasks.filter(task=>task.status==='completed').length;
  return <div className="code-tool-surface"><Provider><LabelsContext.Provider value={resolveCDSLabel}>
    <TurnStatus state={tasks.some(task=>task.status==='in_progress')?'busy':'done'} label={formatInterfaceMessage({defaultMessage:'Updated tasks'})} meta={`${done}/${tasks.length}`} defaultOpen>
      {tasks.map((task,index)=><TurnStatus.Step key={task.id||index} state={task.status==='completed'?'done':task.status==='in_progress'?'busy':'idle'} label={task.content}/>) }
    </TurnStatus>
  </LabelsContext.Provider></Provider></div>;
}
