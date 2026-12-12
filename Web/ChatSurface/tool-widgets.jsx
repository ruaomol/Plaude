import {ui} from './localization.mjs';
import React,{useState} from 'react';
import {Icon} from './reference-compat.jsx';
import {CatalogFallbackIcon} from './catalog-icon.jsx';
import {CallTaskCard} from './call-task.jsx';
import {CodeTaskWidget} from './code-tools.jsx';
import {BotCollaboration} from './bot-collaboration.jsx';
import {ImageGeneration} from './image-generation.jsx';

// cf6694dd5 Z: five rows, then ten, then the complete Skills library.
// Chat chrome/rows: c58f16118 a + c40a790d4 l. Code uses cdfdc14c8 h.
export function ToolWidget({item,onAction,surface='chat',reduced=false,provider}) {
  const [dismissed,setDismissed]=useState(false),[expanded,setExpanded]=useState(false);
  const data=item.widget;if(dismissed||!data)return null;
  if(data.type==='image_generation')return <ImageGeneration data={data} onAction={onAction} reduced={reduced} bot={surface==='bot'} provider={provider||data.provider}/>;
  if(data.type==='bot_collaboration')return <BotCollaboration data={data} eventID={item.id} onAction={onAction} reduced={reduced}/>;
  if(data.type==='background_tasks')return <div className="call-task-cards">{data.items.map(task=><CallTaskCard key={task.id} task={task} onAction={onAction} reduced={reduced}/>)}</div>;
  if(data.type==='tasks'&&surface==='code')return <CodeTaskWidget data={data}/>;
  if(data.type==='tasks')return <section className="task-result-card" aria-label={ui("任务清单")}><header><Icon name="Checklist" customSize={20}/><span>{ui("任务清单")}</span><span className="text-muted">{data.items.filter(x=>x.status==='completed').length}/{data.items.length}</span></header><ol>{data.items.map((task,i)=><li key={i} data-state={task.status}><Icon name={task.status==='completed'?'CheckCircle':task.status==='in_progress'?'CircleDashed':'Circle'} customSize={16}/><span>{task.content}</span></li>)}</ol></section>;
  if(data.type!=='skills')return null;
  const rows=data.skills||[],shown=rows.slice(0,expanded?10:5),more=rows.length>shown.length||data.truncated;
  return <section className={'skill-result-card '+(surface==='code'?'skill-result-code':'')} aria-label={ui("你的技能")}>
    <header><Icon name="Scroll" customSize={20}/><span>{ui("你的技能")}</span><button className="skill-dismiss" type="button" aria-label={ui("关闭技能清单")} onClick={()=>setDismissed(true)}><Icon name="X" customSize={20}/></button></header>
    <div className="skill-result-rows">{shown.map(skill=><div className="skill-result-row" key={skill.name}><div>
      <span className="skill-result-art" aria-hidden="true"><CatalogFallbackIcon entry={skill} kind="skill"/></span><div className="skill-result-description"><span className="skill-result-name">/{skill.name}</span>{skill.description&&<div title={skill.description}>{skill.description.replace(/\s+/g,' ').trim()}</div>}</div>
      <button type="button" className="skill-try h-control shadow-field font-control" onClick={()=>onAction('trySkill',item.id,{name:skill.name})}>{ui("试用")}</button>
    </div></div>)}</div>
    {!rows.length?<footer className="text-muted">{ui("当前没有可用技能")}</footer>:more&&<footer>{!expanded?<button type="button" onClick={()=>setExpanded(true)}>{ui("显示更多")}</button>:<><span>{ui('显示 {shown} / {total} 项技能。',{shown:shown.length,total:data.total||rows.length})} </span><button type="button" onClick={()=>onAction('viewSkills',item.id)}>{ui("查看全部技能")}</button></>}</footer>}
  </section>;
}
