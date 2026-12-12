import React,{createContext,useContext,useMemo} from 'react';
import {ReferenceContent} from './reference-markdown.jsx';
import {RendererEnvironment} from './renderer-host.jsx';
import {CodeMarkdown} from './code-markdown.jsx';
import {IntelligentBlock} from './intelligent-ui/surface.jsx';
import {splitIntelligentContent} from './intelligent-ui/protocol.mjs';
export const TranscriptMotionContext=createContext(false);
function MarkdownContent({text='',streaming=false,files=[],onAction,className='',surface='chat',dialect='response',hideCodeChrome=false,messageID,fileLinks}){
  const parent=useContext(RendererEnvironment),reduced=useContext(TranscriptMotionContext);
  const environment=useMemo(()=>({...parent,reduced:parent.reduced||reduced,onAction:onAction||parent.onAction}),[parent,reduced,onAction]);
  const parts=useMemo(()=>messageID&&dialect==='response'?splitIntelligentContent(text,streaming):[{kind:'markdown',text}],[text,streaming,dialect,messageID]);
  return <RendererEnvironment.Provider value={environment}>{parts.map((part,index)=>part.kind==='intelligent'?<IntelligentBlock key={'ui-'+part.index} part={part} messageID={messageID} streaming={streaming} files={files} surface={surface}/>:surface==='code'&&dialect==='response'&&fileLinks!=='antigravity'?<CodeMarkdown key={'md-'+index} text={part.text} streaming={streaming&&index===parts.length-1} files={files} onAction={onAction} className={className}/>:<ReferenceContent key={'md-'+index} text={part.text} streaming={streaming&&index===parts.length-1} files={files} className={className} surface={surface} human={dialect==='human'} thought={dialect==='thought'} hideCodeChrome={hideCodeChrome} fileLinks={fileLinks}/>)}</RendererEnvironment.Provider>;
}
const fileKey=files=>(files||[]).map(x=>[x.id,x.href,x.path,x.relativePath,x.name,x.title].join('|')).join('\n');
export const Markdown=React.memo(MarkdownContent,(a,b)=>a.text===b.text&&a.streaming===b.streaming&&a.surface===b.surface&&a.dialect===b.dialect&&a.messageID===b.messageID&&a.className===b.className&&a.onAction===b.onAction&&a.hideCodeChrome===b.hideCodeChrome&&a.fileLinks===b.fileLinks&&fileKey(a.files)===fileKey(b.files));
