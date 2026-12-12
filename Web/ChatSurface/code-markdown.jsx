import React,{useContext} from 'react';
import {t as CodeProse,X as TableContext} from '@reference/code-prose';
import {RendererEnvironment} from './renderer-host.jsx';
import {safeLink,linkedFile} from './model.mjs';

export function CodeMarkdown({text='',streaming=false,files=[],onAction,className=''}){
  const environment=useContext(RendererEnvironment);
  let normalized=text;
  for(const file of files)for(const href of [file.path,file.href])if(href&&/\s/.test(href))normalized=normalized.replaceAll(']('+href+')','](<'+href+'>)');
  const action=(kind,value)=>{
    if(kind==='codeLink'){
      const file=linkedFile(value,files);if(file)return (onAction||environment.onAction)('file',file.id);
      const url=safeLink(value);if(url)return (onAction||environment.onAction)('link',url);
      if(value?.startsWith('#'))document.getElementById(value.slice(1))?.scrollIntoView({block:'nearest'});
      return;
    }
    return (onAction||environment.onAction)(kind,value);
  };
  return <RendererEnvironment.Provider value={{...environment,onAction:action}}><div className={'code-prose-host '+className}>
    <TableContext.Provider value={true}><CodeProse typography="prose" size="base" isStreaming={streaming&&!environment.reduced} mayGrow={streaming&&!environment.reduced} paceReveal={streaming&&!environment.reduced}>{normalized}</CodeProse></TableContext.Provider>
  </div></RendererEnvironment.Provider>;
}
