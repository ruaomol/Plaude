import React,{useContext,createContext,useRef,useState,useLayoutEffect} from 'react';
import {jsx,jsxs} from 'react/jsx-runtime';
import {flushSync} from 'react-dom';
import {RendererEnvironment} from './renderer-host.jsx';
import {ReferenceContent} from './reference-markdown.jsx';
import {safeLink,fencedCode} from './model.mjs';
import {cx} from './reference-compat.jsx';
import {qc as Dialog,Provider,Icon} from '@decision/ui';
import {ui} from './localization.mjs';
import {normalizeInline} from '@reference/renderer-core';
export {jsx,jsxs,flushSync,cx};
export {Fragment,useId,useRef,useContext,useState,useEffect,useLayoutEffect,useEffectEvent,useSyncExternalStore,createContext,createElement,forwardRef,memo,use} from 'react';
export {useStableCallback,loadModule,noop,identity,featureOff,reportError} from './renderer-host.jsx';
export const featureOn=()=>true;
export const annotateError=error=>error;
export const noTelemetry=()=>undefined;
export const identityFactory=()=>value=>value;
export const onceFactory=()=>callback=>callback();
export const noCutRule={cut:()=>undefined};
export const noMentionRules=()=>noCutRule;
export const inlineDecorator={decorate:text=>normalizeInline(text)};
export function runGuarded(callback){let result,called=false;return()=>{if(!called){result=callback();called=true;}return result;};}
export const noLinkifier=()=>undefined;
export const codeFeature=()=>({on:true,inPayload:false});
export const codeSize=size=>({'data-size':size==='base'?'md':size||'md'});
export const rtlPattern=/[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF\u{10800}-\u{10FFF}\u{1E800}-\u{1EFFF}]/u;
export const hasRTL=text=>rtlPattern.test(text);
export const paceContext=createContext(undefined);
export const direction=text=>hasRTL(text)?'rtl':undefined;
export const useReducedMotion=()=>useContext(RendererEnvironment).reduced;
export const ImageBoundary=({children})=><span className="contents">{children}</span>;
export const linkShape=node=>({href:node.url,labelText:null});
export function CodeLink({href,children,...props}){
  const environment=useContext(RendererEnvironment);
  return <a className="prose-link" href={safeLink(href)||'#'} data-link-source={href} onClick={event=>{event.preventDefault();environment.onAction('codeLink',href);}}>{children}</a>;
}
export function CodeInline({children,...props}){
  const environment=useContext(RendererEnvironment);
  return <code dir="ltr" {...props} onClick={()=>environment.onAction('codeLink',String(children))}>{children}</code>;
}
export const CodeImage=({alt})=><span>{alt||'Image'}</span>;
export const CodeMention=({label})=><span>{label}</span>;
export const CodeCheckbox=({checked})=><input type="checkbox" checked={Boolean(checked)} disabled readOnly/>;
export const CodeIssue=({node})=><span>{node.text}</span>;
export const CodeSearchTree=({content})=><pre>{content}</pre>;
export const CodeDiagram=({codeBlock})=>codeBlock;
export function CodeExpandedTable({children,isStreaming,dir,className,style}){
  const ref=useRef(null),[overflow,setOverflow]=useState(false),[open,setOpen]=useState(false);
  useLayoutEffect(()=>{
    const node=ref.current;if(!node)return;
    const measure=()=>setOverflow(node.scrollWidth>node.clientWidth+3);
    const observer=new ResizeObserver(measure);observer.observe(node);for(const child of node.children)observer.observe(child);measure();return()=>observer.disconnect();
  },[children]);
  const table=<table className="[&_td]:min-w-24 [&_th]:min-w-24" style={isStreaming?{tableLayout:'fixed'}:undefined}>{children}</table>;
  return <div dir={dir} className={'relative prose-scroll overflow-visible '+(className||'')} style={style}>
    <div ref={ref} className="epitaxy-table-scroll prose-scroll rounded border [&>table]:rounded-none [&>table]:border-0" data-overflowing={overflow?'':undefined} tabIndex={overflow?0:undefined}>{table}</div>
    {overflow&&<button type="button" className="code-table-expand" aria-label={ui('展开表格')} onClick={()=>setOpen(true)}><Icon name="Expand" size="sm"/></button>}
    <Provider><Dialog.Root open={open} onOpenChange={setOpen}><Dialog.Popup size="3xl" className="code-tool-surface code-table-dialog"><Dialog.Header>{ui('表格')}</Dialog.Header><div className="code-prose-host"><div data-cds="Prose" data-prose-font="sans" className="prose"><div className="epitaxy-table-scroll prose-scroll rounded border">{table}</div></div></div></Dialog.Popup></Dialog.Root></Provider>
  </div>;
}
export function CodeMath({value,display,open}){
  return <ReferenceContent text={display?'$$\n'+value+'\n$$':'$'+value+'$'} streaming={Boolean(open)} surface="popover"/>;
}
export function CodeFence({text,lang,rawLang,bare,...props}){
  return <div className="code-fence" data-not-prose="" {...props}><ReferenceContent text={fencedCode(text,rawLang||lang)} surface="popover" hideCodeChrome={bare}/></div>;
}
export function CodeFallback({text,isStreaming}){
  return <ReferenceContent text={text} streaming={isStreaming} surface="popover"/>;
}
export class CodeErrorBoundary extends React.Component {
  constructor(props){super(props);this.state={error:null};}
  static getDerivedStateFromError(error){return {error};}
  componentDidCatch(error){console.error('Code renderer:',error);}
  render(){if(!this.state.error)return this.props.children;const fallback=this.props.fallback;return typeof fallback==='function'?fallback(this.state.error):fallback;}
}
