import React,{useLayoutEffect,useRef} from 'react';
import {AnimatePresence,motion,useIsPresent} from 'motion/react';
import {Ci as SegmentedControl} from '@reference/sidebar-ui';
import {ui} from './localization.mjs';
import {SidebarIcon} from './sidebar-icon.jsx';

let sidebarStage=null,sidebarGeometry=null;
function paintSidebarGeometry(){
  if(!sidebarStage||!sidebarGeometry)return;
  const {railWidth,chromeWidth}=sidebarGeometry,width=railWidth+'px',chrome=chromeWidth+'px';
  if(sidebarStage.style.width!==width)sidebarStage.style.width=width;
  if(sidebarStage.style.getPropertyValue('--plaude-sidebar-chrome-width')!==chrome)sidebarStage.style.setProperty('--plaude-sidebar-chrome-width',chrome);
}
if(typeof window!=='undefined')window.plaudeSidebarGeometry=geometry=>{
  if(!Number.isFinite(geometry?.railWidth)||!Number.isFinite(geometry?.chromeWidth)||geometry.chromeWidth<=0)return;
  sidebarGeometry={railWidth:Math.max(0,Math.min(geometry.chromeWidth,geometry.railWidth)),chromeWidth:geometry.chromeWidth};
  paintSidebarGeometry();
};

// A single original CDS control stays mounted across all three workspaces.
// Only the content below it changes, so its thumb can follow the selection.
export function BotModeIcon({className=''}) {
  return <svg className={'bot-mode-icon '+className} viewBox="0 0 20 20" fill="none" aria-hidden="true">
    <path className="bot-mode-shell" d="M5.8 3.45C8.15 2.55 11.9 2.6 14.15 3.65c1.85.85 2.75 3.15 2.6 6.05-.15 3.3-1.05 5.7-3.05 6.55-2.1.9-5.75.8-7.9-.2-1.9-.9-2.65-3.05-2.55-5.95.1-3.2.65-5.8 2.55-6.65Z" stroke="currentColor" strokeWidth="1.4"/>
    <g className="bot-mode-eyes" stroke="currentColor" strokeWidth="1.65" strokeLinecap="round"><path d="M7.5 8.4v2.8M12.5 8.4v2.8"/></g>
  </svg>;
}

export function WorkspaceModeControl({snapshot,onChange}) {
  return <motion.div layout={snapshot.reducedMotion?false:'position'} initial={false} transition={{layout:{duration:.24,ease:[.22,.75,.25,1]}}} className="sidebar-mode workspace-mode"><SegmentedControl
    segments={[
      {value:'chat',label:<><SidebarIcon name="Chats" size="auto"/><span className="workspace-mode-name">{ui('对话')}</span></>,tooltip:ui('对话')},
      {value:'code',label:<><SidebarIcon name="Code" size="auto"/><span className="workspace-mode-name">Code</span></>,tooltip:'Code'},
      {value:'bot',label:<><BotModeIcon/><span className="workspace-mode-name">Bot</span></>,tooltip:'Bot'}
    ]}
    value={snapshot.mode} onChange={onChange} fullWidth size="xs"
    disabled={snapshot.disabled} tooltipSide="bottom" aria-label={ui('工作模式')}/></motion.div>;
}

function WorkspacePane({children,reduced,mode}) {
  const present=useIsPresent();
  const root=useRef(null);
  useLayoutEffect(()=>{if(!present&&root.current?.contains(document.activeElement))document.activeElement?.blur();},[present]);
  return <motion.div ref={root} className="workspace-sidebar-pane" data-workspace-pane={mode} inert={!present?true:undefined} aria-hidden={!present?true:undefined}
    initial={reduced?false:{opacity:0,y:3}} animate={{opacity:1,y:0}}
    exit={reduced?{opacity:0,transition:{duration:0}}:{opacity:0,transition:{duration:mode==='bot'?.08:.10,ease:[.22,.75,.25,1]}}}
    transition={{duration:reduced?0:.22,ease:[.22,.75,.25,1]}}>
    {children}
  </motion.div>;
}

export function WorkspaceSidebarTransition({mode,reduced,children}) {
  const stage=useRef(null);
  useLayoutEffect(()=>{const element=stage.current;sidebarStage=element;return()=>{if(sidebarStage===element)sidebarStage=null;};},[]);
  useLayoutEffect(()=>{if(sidebarGeometry)paintSidebarGeometry();else if(stage.current)stage.current.style.width=mode==='bot'?'88px':'100%';},[mode]);
  return <div ref={stage} className="workspace-sidebar-stage"><AnimatePresence initial={false}>
    <WorkspacePane key={mode} reduced={reduced} mode={mode}>{children}</WorkspacePane>
  </AnimatePresence></div>;
}
