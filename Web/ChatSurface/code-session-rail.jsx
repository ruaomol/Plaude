import React from 'react';
import {RailCards} from '@desktop/rail';
import {RailCard} from '@desktop/card';
import {RailRow,RailIcon,RailRowButton,railRowButtonClass,RailPath,RailSessionContext} from '@desktop/row';
import {ProgressList} from '@desktop/progress';
import {PanelStyleContext,RailPanelStyle} from '@desktop/panel';
import {RailTitle} from './code-rail-artwork.jsx';
import {useCodeRailMotion} from './code-rail-motion.js';
import {formatInterfaceMessage} from './localization.mjs';

const ui=text=>formatInterfaceMessage({defaultMessage:text});
const title=(id,label)=><RailTitle section={id}>{ui(label)}</RailTitle>;
const rowClass=railRowButtonClass+' rail-line';

function Command({label,onClick,disabled}) {
  return <RailRowButton className="rail-command" disabled={disabled} onClick={onClick}>
    {ui(label)}
  </RailRowButton>;
}

function Environment({snapshot:s,action}) {
  const {workspaceName,workspacePath='',branch,additionalFolders=[]}=s;
  return <>
    <RailRow icon="Computer">{ui('This computer')}</RailRow>
    <RailRowButton data-action="folder" label={ui('Open working folder')} hint={workspacePath}
                   onClick={()=>action('folder')} className={rowClass}>
      <RailIcon name="Folder"/>
      <span className="min-w-0 flex-1 truncate">{workspaceName}</span>
    </RailRowButton>
    {branch&&<RailRow icon="GitBranch" hint={branch}>{branch}</RailRow>}
    {additionalFolders.map(path=><RailRow key={path} icon="Folder" hint={path}><RailPath path={path}/></RailRow>)}
  </>;
}

function Context({snapshot:{used=0,maximum=0,categories=[],skills=[]}}) {
  const pct=maximum>0?Math.min(100,Math.round(used*100/maximum)):0;
  return <>
    <div className="rail-usage">
      <RailIcon name="Capacity"/>
      {maximum>0?<div className="rail-meter">
      <div className="rail-totals">
        <span>{used.toLocaleString()} <span className="rail-note">/ {maximum.toLocaleString()}</span></span>
        <span>{pct}%</span>
      </div>
      <div className="rail-track" aria-hidden="true">
        <div style={{transform:'scaleX('+Math.min(1,used/maximum)+')'}}/>
      </div>
      </div>:<span className="rail-empty">{ui('No usage data yet')}</span>}
    </div>
    {categories.map(c=><RailRow key={c.id} trailing={<span className="rail-note">{c.tokens.toLocaleString()}</span>}>
      {c.label}
    </RailRow>)}
    {skills.map(skill=><RailRow key={skill} icon="Scroll">{skill}</RailRow>)}
  </>;
}

function Connectors({items,action}) {
  if(!items.length)return <RailRowButton className={rowClass} onClick={()=>action('connectors')}>
    <RailIcon name="Connectors"/>{ui('Manage connectors')}
  </RailRowButton>;
  return items.map(item=>{
    const status=item.status==='disabled'?'Disabled':item.status==='needs_auth'?'Authentication required':'Configured';
    return <RailRow key={item.id} icon="Connectors" trailing={<span className="rail-note">{ui(status)}</span>}>{item.name}</RailRow>;
  });
}

// Keep the upstream flat rail, disclosure, grab areas, preferences and menu.
// Secondary commands occupy the card's native trailing slot when expanded.
export function Rail({snapshot:s,action}) {
  const art=useCodeRailMotion(s);
  const {plan=[],outputs=[],connectors=[],maximum=0,used=0,changedFiles=0}=s;
  const cards={
    environment:<RailCard id="environment" title={title('environment','Environment')} summary={s.workspaceName}
        trailing={<Command label="Save as environment" onClick={()=>action('saveEnvironment')}/>}>
      <Environment snapshot={s} action={action}/>
    </RailCard>,
    context:<RailCard id="context" title={title('context','Context')}
        summary={maximum?Math.round(100*used/maximum)+'%':undefined}
        trailing={maximum>0?<Command label="Compact session" disabled={s.busy} onClick={()=>action('compact')}/>:undefined}>
      <Context snapshot={s}/>
    </RailCard>,
    connectors:<RailCard id="connectors" title={title('connectors','Connectors')} summary={String(connectors.length)}
        trailing={connectors.length?<Command label="Manage connectors" onClick={()=>action('connectors')}/>:undefined}>
      <Connectors items={connectors} action={action}/>
    </RailCard>,
    progress:plan.length>0&&<RailCard id="progress" title={title('progress','Progress')}
        summary={plan.filter(step=>step.status==='completed').length+' / '+plan.length} summaryWhileOpen>
      <ProgressList todos={plan} live={s.running} conversationUuid={s.sessionID} disableCommentAttachment/>
    </RailCard>,
    outputs:outputs.length>0&&<RailCard id="outputs" title={title('outputs','Outputs')} summary={String(outputs.length)}>
      {outputs.map(file=><RailRowButton key={file.id} label={file.title} hint={file.path} className={rowClass}
          onClick={()=>action('output',file.id)}>
        <RailIcon name="File"/>
        <span className="min-w-0 flex-1 truncate">{file.title}</span>
        <span className="rail-note">{file.kind}</span>
      </RailRowButton>)}
    </RailCard>,
    pullRequests:s.git&&<RailCard id="pullRequests" title={title('pullRequests','Changes')} summary={String(changedFiles)}
        trailing={changedFiles?<Command label="Commit changes" disabled={s.busy} onClick={()=>action('commit')}/>:undefined}>
      <RailRowButton onClick={()=>action('changes')} className={rowClass}>
        <RailIcon name="ChangesPlusMinus"/>
        {changedFiles?<>
          <span className="text-success">+{s.additions||0}</span>
          <span className="text-danger">−{s.deletions||0}</span>
        </>:<span className="rail-empty">{ui('No changes')}</span>}
      </RailRowButton>
    </RailCard>
  };
  return <RailSessionContext.Provider value={s.sessionID}>
    <PanelStyleContext.Provider value={RailPanelStyle}>
      <aside ref={art} data-session-rail-flat="" inert={s.presented===false} data-testid="code-session-rail"
             className="desktop-session-rail relative flex min-h-0 flex-col font-sans outline-none"
             aria-label={ui('Session rail')} tabIndex={-1}>
        <div className="scroll-fade-y min-h-0 flex-1 overflow-y-auto overscroll-contain [scrollbar-width:none] [&::-webkit-scrollbar]:hidden">
          <RailCards cards={cards} detailsAnswered={false}/>
        </div>
      </aside>
    </PanelStyleContext.Provider>
  </RailSessionContext.Provider>;
}
