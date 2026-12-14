import React,{useLayoutEffect,useRef} from 'react';
import {Terminal} from '@xterm/xterm';
import {FitAddon} from '@xterm/addon-fit';
import {WebLinksAddon} from '@xterm/addon-web-links';
import '@xterm/xterm/css/xterm.css';
export default function ShellTerminal({snapshot,onAction}) {
 const container=useRef(null),instance=useRef(null),last=useRef(0);
 useLayoutEffect(()=>{const terminal=new Terminal({fontFamily:'"SFMono-Regular", Menlo, monospace',fontSize:12,scrollback:10000,screenReaderMode:true,cursorBlink:!snapshot.reducedMotion,cursorStyle:'bar',macOptionIsMeta:true}),fit=new FitAddon();terminal.loadAddon(fit);terminal.loadAddon(new WebLinksAddon((event,url)=>{event.preventDefault();onAction('shellLink',url);}));terminal.open(container.current);instance.current=terminal;const input=terminal.onData(data=>onAction('shellInput',data)),size=terminal.onResize(({cols,rows})=>onAction('shellResize',JSON.stringify({cols,rows})));let frame;const observer=new ResizeObserver(()=>{cancelAnimationFrame(frame);frame=requestAnimationFrame(()=>fit.fit());});observer.observe(container.current);fit.fit();terminal.focus();return()=>{observer.disconnect();cancelAnimationFrame(frame);input.dispose();size.dispose();terminal.dispose();instance.current=null;};},[]);
 useLayoutEffect(()=>{
  // xterm draws its own selection. Read the explicit scheme during a theme
  // switch, before the parent layout effect updates the document.
  const mode=snapshot.dark?'dark':'light';
  const selection=getComputedStyle(container.current).getPropertyValue('--plaude-selection-'+mode).trim();
  const theme=snapshot.dark?{background:'#1b1b19',foreground:'#eeece5',cursor:'#eeece5'}:{background:'#ffffff',foreground:'#141413',cursor:'#141413'};
  if(selection&&!matchMedia('(forced-colors: active)').matches){
   theme.selectionBackground=selection;
   theme.selectionInactiveBackground=selection;
  }
  instance.current.options.theme=theme;
 },[snapshot.dark]);
 useLayoutEffect(()=>{if(!instance.current)return;instance.current.options.cursorBlink=!snapshot.reducedMotion;for(const chunk of snapshot.output||[]){if(chunk.sequence<=last.current)continue;instance.current.write(Uint8Array.from(atob(chunk.data),character=>character.charCodeAt(0)));last.current=chunk.sequence;}},[snapshot.output,snapshot.reducedMotion]);
 return <div ref={container} className="workspace-shell-terminal" aria-label="Terminal"/>;
}
