import React,{useLayoutEffect,useRef,useState} from 'react';
import {CodexApprovalFrame,CodexApprovalHeading} from '@codex/approval-reference';
import {CodexGlyph} from './codex-glyph.jsx';
import {ui} from './localization.mjs';

const headerByKind={
  command:{label:'终端',icon:'approvalTerminal',title:'允许 Codex 运行此命令？'},
  network:{label:'访问互联网',icon:'approvalPermission',title:'允许 Codex 访问互联网？'},
  patch:{label:'修改文件',icon:'approvalEdit',title:'允许 Codex 修改以下文件？'},
  permissions:{label:'工具权限',icon:'approvalPermission',title:'允许 Codex 获取以下权限？'},
  mcp:{label:'工具权限',icon:'mcp'}
};

const choiceLabels=new Map([
  ['Allow once','允许一次'],['Allow this turn','允许本轮'],['Allow for this conversation','允许本次对话'],
  ['Allow all edits','允许全部编辑'],['Allow similar commands','允许类似命令'],['Always allow host','始终允许该主机'],
  ['Always deny host','始终拒绝该主机'],['Deny','拒绝'],['Cancel','取消'],['Continue','继续']
]);
const choiceLabel=option=>ui(choiceLabels.get(option.label)??option.label);

function CommandPreview({command}) {
  const [open,setOpen]=useState(false),[overflows,setOverflows]=useState(false);
  const preview=useRef(null);
  useLayoutEffect(()=>{
    const node=preview.current;
    if(!node||open)return;
    const measure=()=>setOverflows(node.scrollHeight>node.clientHeight+1);
    const observer=new ResizeObserver(measure);
    observer.observe(node);
    measure();
    return ()=>observer.disconnect();
  },[command,open]);
  return <div className="codex-approval-command">
    <pre ref={preview} className={open?'is-expanded':undefined} tabIndex={0}><code>{command}</code></pre>
    {(overflows||open)&&<button type="button" className="codex-approval-expand" aria-expanded={open} onClick={()=>setOpen(!open)}>{ui(open?'收起':'展开')}</button>}
  </div>;
}

function ApprovalChoice({option,busyID,disabled,onChoose,shortcut,primary=false}) {
  return <button type="button" className={primary?'codex-approval-button is-primary':'codex-approval-button'}
    disabled={disabled} aria-busy={busyID===option.id||undefined} aria-keyshortcuts={shortcut}
    data-testid={'permission-'+option.id} onClick={()=>onChoose(option.id)}>
    {choiceLabel(option)}
  </button>;
}

function ApprovalActions({once,dismissals,scoped,escapeChoice,busyID,disabled,onChoose}) {
  const [open,setOpen]=useState(false);
  const trigger=useRef(null),menu=useRef(null);
  const split=Boolean(once&&scoped.length);
  const close=()=>{setOpen(false);trigger.current?.focus({preventScroll:true});};
  useLayoutEffect(()=>{
    if(open)menu.current?.querySelector('button:not(:disabled)')?.focus({preventScroll:true});
  },[open]);
  const onMenuKey=event=>{
    if(event.key==='Escape'){
      event.preventDefault();event.stopPropagation();close();return;
    }
    const choices=[...menu.current.querySelectorAll('button:not(:disabled)')];
    if(!choices.length||!['ArrowDown','ArrowUp','Home','End'].includes(event.key))return;
    event.preventDefault();event.stopPropagation();
    const active=choices.indexOf(document.activeElement);
    const next=event.key==='Home'?0:event.key==='End'?choices.length-1:(active+choices.length+(event.key==='ArrowDown'?1:-1))%choices.length;
    choices[next].focus({preventScroll:true});
  };
  return <div className="codex-approval-footer"
    onBlur={event=>{if(!event.currentTarget.contains(event.relatedTarget))setOpen(false);}}>
    <div className="codex-approval-action-row">
      {dismissals.length>0&&<div className="codex-approval-dismissals">
        {dismissals.map(option=><ApprovalChoice key={option.id} option={option} busyID={busyID}
          disabled={disabled} onChoose={onChoose} shortcut={option===escapeChoice?'Escape':undefined}/>)}
      </div>}
      {(once||scoped.length>0)&&<div className={'codex-approval-positive'+(split?' is-split':'')}>
        {once&&<ApprovalChoice option={once} busyID={busyID} disabled={disabled} onChoose={onChoose} shortcut="Meta+Enter" primary/>}
        {scoped.length>0&&<button type="button" ref={trigger} className={'codex-approval-button codex-approval-scope'+(split?' is-primary':'')}
          aria-label={ui('更多权限选项')} aria-haspopup="menu" aria-expanded={open} disabled={disabled}
          onClick={()=>setOpen(!open)} onKeyDown={event=>{
            if(event.key==='ArrowDown'||(open&&event.key==='Escape')){
              event.preventDefault();event.stopPropagation();setOpen(event.key==='ArrowDown');
            }
          }}>
          {!split&&ui('更多权限选项')}<CodexGlyph name="down"/>
        </button>}
      </div>}
    </div>
    {open&&scoped.length>0&&<div ref={menu} role="menu" className="codex-approval-menu" onKeyDown={onMenuKey}>
      {scoped.map(option=><button key={option.id} type="button" role="menuitem" disabled={disabled}
        data-testid={'permission-'+option.id} onClick={()=>{close();onChoose(option.id);}}>
        <span>{choiceLabel(option)}</span>{option.detail&&<small>{option.detail}</small>}
      </button>)}
    </div>}
  </div>;
}

function DiffPreview({diff}) {
  const lines=diff.split('\n');
  return <details className="codex-approval-diff">
    <summary>{ui('代码变更')}</summary>
    <pre tabIndex={0} aria-label={ui('代码变更')}><code>{lines.map((line,index)=>{
      const kind=line.startsWith('+++')||line.startsWith('---')||line.startsWith('@@')?'context':line.startsWith('+')?'added':line.startsWith('-')?'removed':undefined;
      return <span key={index} data-line-kind={kind}>{line}{index<lines.length-1?'\n':''}</span>;
    })}</code></pre>
  </details>;
}

export function CodexApprovalCard({prompt,disabled=false,busyID=null,error,onChoose}) {
  const options=prompt.options||[];
  const once=options.find(option=>option.kind==='allow');
  const dismissals=options.filter(option=>option.kind==='deny'||option.kind==='cancel');
  const escapeChoice=dismissals.find(option=>option.kind==='deny')??dismissals[0];
  const scoped=options.filter(option=>option!==once&&!dismissals.includes(option));
  const network=(prompt.kind==='command'||prompt.kind==='permissions')&&prompt.title==='Internet access';
  const header=headerByKind[network?'network':prompt.kind]||headerByKind.permissions;
  const terminalInput=prompt.kind==='command'&&prompt.title==='Terminal input';
  const title=terminalInput?ui('允许 Codex 向终端发送输入？'):header.title?ui(header.title):prompt.title;
  const locked=disabled||busyID!==null;
  const onKeyDown=event=>{
    if(locked||event.nativeEvent.isComposing||event.target.closest('[role=menu]'))return;
    const choice=event.key==='Escape'?escapeChoice:event.key==='Enter'&&event.metaKey?once:undefined;
    if(!choice)return;
    event.preventDefault();event.stopPropagation();onChoose(choice.id);
  };
  return <CodexApprovalFrame className="codex-approval" data-codex-approval-surface="" data-approval-kind={prompt.kind} aria-busy={busyID!==null||undefined} onKeyDown={onKeyDown}>
    <div className="codex-approval-body">
      <div className="codex-approval-heading" role="alert" aria-atomic="true">
        <CodexApprovalHeading title={title} subtitle={prompt.subagent?ui('由 {name} 请求',{name:prompt.subagent}):undefined}
          headerContent={<><CodexGlyph name={header.icon}/><span>{ui(header.label)}</span></>}/>
      </div>
      {prompt.command&&<CommandPreview key={prompt.command} command={prompt.command}/>}
      {(prompt.path||prompt.context||prompt.diff)&&<div className="codex-approval-detail">
        {prompt.path&&<pre tabIndex={0}>{prompt.path}</pre>}
        {prompt.context&&<pre tabIndex={0}>{prompt.context}</pre>}
        {prompt.diff&&<DiffPreview diff={prompt.diff}/>}
      </div>}
    </div>
    {error&&<p role="alert" className="codex-approval-error">{error}</p>}
    <ApprovalActions once={once} dismissals={dismissals} scoped={scoped} escapeChoice={escapeChoice} busyID={busyID} disabled={locked} onChoose={onChoose}/>
  </CodexApprovalFrame>;
}
