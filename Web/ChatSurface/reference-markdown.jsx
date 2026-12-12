import React,{createContext,useContext,useMemo,useEffect,useState} from 'react';
import {StreamingMarkdown,HumanText,zn as boundMathDepth,Rn as mathPaintBoundary} from '@reference/renderer-core';
import {responseComponents,ProseContext,ProseStreamingContext,tableOptions} from '@reference/prose';
import {compactLists} from '@reference/lists';
import {breaks} from '@reference/breaks';
import {safeLink,linkedFile} from './model.mjs';
import {RendererEnvironment} from './renderer-host.jsx';
import {latexPlugin,mathAccessibility} from '@reference/math';
import {botMentions} from './bot-mentions.mjs';
import {BotMention} from './bot-collaboration.jsx';
import {BotDisclosure} from './bot-disclosure.jsx';
import {ui} from './localization.mjs';
import {Icon} from './reference-compat.jsx';
import {AntigravityFile} from './antigravity-file.jsx';
import {antigravityProseFileLabel,registeredAntigravityFile} from './antigravity-file.mjs';
const plugins=[compactLists,latexPlugin,breaks];
let katexPromise;
function useMathFormatter(text){
  const [formatter,setFormatter]=useState(null);
  useEffect(()=>{if(!/[\\$]/.test(text))return;let mounted=true;
    katexPromise??=import('plaude-chat://reference/assets/v1/c5d5b1bbe-31PVqlSC.js');
    katexPromise.then(module=>{if(mounted)setFormatter(()=>module.default);}).catch(error=>console.error('Math formatter:',error));
    return()=>{mounted=false;};
  },[/[\\$]/.test(text)]);
  return useMemo(()=>formatter?[[formatter,{errorColor:'inherit',output:'htmlAndMathml',strict:false}],mathAccessibility,boundMathDepth,mathPaintBoundary]:[],[formatter]);
}
const ProseFiles=createContext([]);
function ProseLink({node,href,children,...props}) {
  return <a {...props} href={safeLink(href)||'#'} data-link-source={href}>{children}</a>;
}
function AntigravityProseLink({href,children,...props}) {
  const environment=useContext(RendererEnvironment);
  const files=useContext(ProseFiles);
  const file=registeredAntigravityFile(href,files);
  if(!file)return <ProseLink {...props} href={href}>{children}</ProseLink>;
  const label=antigravityProseFileLabel(Array.isArray(children)&&children.length===1?children[0]:children,file);
  return <bdi className="ag-prose-file" data-quotable-inline="true">
    <AntigravityFile path={file.path||file.href||file.name} title={file.path} label={label} className="is-inline"
      onOpen={event=>{event.stopPropagation();environment.onAction('file',file.id);}}/>
  </bdi>;
}
const components={...responseComponents,
  // File opening and external navigation are native capabilities. React keeps
  // the original prose/code components live; model HTML is never executed.
  a:ProseLink,
  img:({alt})=><span>{alt||'Image'}</span>,
  'bot-mention':function Mention({botId,botid}){const env=useContext(RendererEnvironment);return <BotMention inline bot={env.bots?.find(b=>b.id===(botId||botid))} onAction={env.onAction} reduced={env.reduced}/>;}
};
const CodeBlock=responseComponents.pre||'pre',Table=responseComponents.table||'table';
function BotCode(props){
 const env=useContext(RendererEnvironment);
 const raw=node=>node?.type==='text'?node.value:(node?.children||[]).map(raw).join('');
 const text=raw(props.node),language=(props.node?.children?.[0]?.properties?.className||[]).find?.(v=>v.startsWith('language-'))?.slice(9)||'';
 return <BotDisclosure className="bot-code-result" reduced={env.reduced} summary={<><Icon name="Code" customSize={15}/><span>{ui('代码')}</span>{language&&<small>{language}</small>}<span className="bot-code-peek" aria-hidden="true">{text.trim().split('\n')[0]}</span><Icon name="CaretDown" customSize={12}/></>}><div className="bot-code-full"><CodeBlock {...props}/></div></BotDisclosure>;
}
function BotTable(props){return <div className="bot-table-result"><Table {...props}/></div>;}
const botComponents={...components,pre:BotCode,table:BotTable};
const antigravityComponents={...components,a:AntigravityProseLink};
export function ReferenceContent({text='',human=false,thought=false,streaming=false,surface='chat',className='',files=[],hideCodeChrome=false,fileLinks}){
  const environment=useContext(RendererEnvironment),live=streaming&&!environment.reduced;
  const antigravity=fileLinks==='antigravity';
  const mathPlugins=useMathFormatter(human?'':text);
  const remarkPlugins=useMemo(()=>[...plugins,...(environment.bots?.length?[[botMentions,{bots:environment.bots,excludeID:environment.botActorID,explicitOnly:environment.botRoom}]]:[])],[environment.bots,environment.botActorID,environment.botRoom]);
  const value=useMemo(()=>({typography:thought||surface==='popover'?'inherit':'response',headingLevelOffset:0,emitSourcePositions:false,dialect:'chat',flagShowCodeHeader:!hideCodeChrome,renderMermaidAsCode:true}),[thought,surface,hideCodeChrome]);
  let normalized=text;
  for(const file of files)for(const href of [file.path,file.href,antigravity&&file.relativePath])if(href&&/\s/.test(href))normalized=normalized.replaceAll(']('+href+')','](<'+href+'>)');
  const click=event=>{
    const anchor=event.target.closest('a');
    if(anchor){
      event.preventDefault();
      const href=anchor.dataset.linkSource||anchor.getAttribute('href');
      const file=antigravity?undefined:linkedFile(href,files);
      const url=safeLink(href);
      if(file)environment.onAction('file',file.id);
      else if(url)environment.onAction('link',url);
      else if(antigravity&&href?.startsWith('#'))document.getElementById(href.slice(1))?.scrollIntoView({block:'nearest'});
      return;
    }
    const code=event.target.closest('code');if(code&&!code.closest('pre')){const file=(antigravity?registeredAntigravityFile:linkedFile)(code.textContent,files);if(file){event.preventDefault();environment.onAction('file',file.id);}}
  };
  const classes='standard-markdown grid-cols-1 grid [&_>_*]:min-w-0 gap-3 [&_>_*:last-child]:mb-0 '+className;
  return <div className="reference-prose-host" onClick={click}>
    {human?<div className={'standard-markdown '+className}><HumanText text={text}/></div>:
      <ProseContext.Provider value={value}><ProseStreamingContext.Provider value={live}><ProseFiles.Provider value={files}>
        <StreamingMarkdown components={antigravity?antigravityComponents:environment.botDialogue&&!thought?botComponents:components} remarkPlugins={remarkPlugins} rehypePlugins={mathPlugins} remarkRehypeOptions={tableOptions} urlTransform={href=>href} isStreaming={live} holdBack={live&&surface!=='duet'} wordFade={live&&!thought&&surface==='chat'} mountedTextShown={!streaming} className={classes}>{normalized}</StreamingMarkdown>
      </ProseFiles.Provider></ProseStreamingContext.Provider></ProseContext.Provider>}
  </div>;
}
