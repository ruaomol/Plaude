import React from 'react';
import {PanelSection,PanelStack,PanelHosted,PanelStyle,panelChrome} from '@reference/task-panel';
import {TaskFileRow} from '@reference/task-file';
import {cl as Button,Hl as Icon} from '@reference/sidebar-ui';
import {ui,formatInterfaceMessage} from './localization.mjs';
import {ProgressIllustration} from './progress-illustration.jsx';

// The original panel owns its disclosure grid, caret, hover, focus and density.
// Only observed Pi events and native file actions cross this adapter.
const panelStyle={tooltipSide:'top',tooltipSideOffset:4,flat:false};
export function TaskPanel({snapshot,onAction}) {
  const state=snapshot.activity||{},expanded=state.expanded||{};
  const section=(key,title,children,action)=><PanelSection key={key} title={ui(title)} isExpanded={expanded[key]!==false} onToggle={()=>onAction('activityToggle',key)} headerLeftAction={action} disableTransition={snapshot.reducedMotion}>{children}</PanelSection>;
  const files=(items=[])=>items.map(file=><TaskFileRow key={file.filePath} file={file} isSelected={file.filePath===state.selectedPath} onClick={file=>onAction('activityFile',file.filePath)}/>);
  const illustration=(name,width,height)=>name==='session-progress'?<ProgressIllustration dark={snapshot.dark}/>:<img aria-hidden="true" src={`plaude-chat://reference/native/Activity/Sidebar/${name}${snapshot.dark?'-dark':''}.svg`} width={width} height={height}/>;
  const empty=(text,art)=><div className="flex flex-col items-start gap-3">{art}<p className="font-small text-muted-as-secondary">{ui(text)}</p></div>;
  return <div className="task-panel-document" data-testid="original-task-panel"><PanelStyle.Provider value={panelStyle}><PanelHosted.Provider value={true}><PanelStack chrome={panelChrome}>
    {section('progress','进度',state.plan?.length?<div className="flex flex-col gap-3">{state.plan.map((step,i)=><div key={`${i}:${step.content}`} className="flex items-start gap-2.5 py-1"><Icon name={step.status==='completed'?'CheckCircle':step.status==='in_progress'?'ProgressQuarter':'Circle'} size="sm" className={step.status==='completed'?'text-success':'text-muted'}/><span className="text-body text-secondary">{step.content}</span></div>)}</div>:empty('较长任务的进度会显示在这里。',illustration('session-progress',117,66)))}
    {section('folder','工作文件夹',state.outputs?.length?<div className="-my-1">{files(state.outputs)}</div>:empty('查看并打开本次任务创建的文件。',illustration('session-artifacts',63,43)),<Button iconOnly variant="ghost" size="sm" icon="Folder" aria-label={ui('打开工作文件夹')} onClick={event=>{event.stopPropagation();onAction('activityFolder');}}/>)}
    {section('context','上下文',state.references?.length||state.tools?.length||state.sources?.length?<div className="flex flex-col gap-2">
      {state.tools?.length>0&&<><div className="font-small text-muted-as-secondary">{ui('工具')}</div>{state.tools.map(tool=><div key={tool.name} className="flex items-center gap-2.5 rounded px-1 py-1.5 text-secondary" title={tool.title}><span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-md bg-alpha-1 text-muted-as-secondary"><Icon name={tool.symbol||'Tool'} size="sm"/></span><span className="min-w-0 flex-1 truncate text-body">{formatInterfaceMessage({defaultMessage:tool.title})}</span><span className="text-caption text-muted-as-secondary tabular-nums">{tool.count}</span></div>)}</>}
      {files(state.references)}
      {state.sources?.map(url=><Button key={url} variant="ghost" className="w-full justify-start" icon="Globe" onClick={()=>onAction('activitySource',url)}>{new URL(url).hostname}</Button>)}
    </div>:empty('记录本次任务使用的工具和引用文件。',illustration('session-context',114,56)))}
  </PanelStack></PanelHosted.Provider></PanelStyle.Provider></div>;
}
