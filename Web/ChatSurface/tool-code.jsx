import React from 'react';
import {ToolCodeCell} from '@reference/tool-code';
import {ui} from './localization.mjs';

export function ToolSections({sections=[]}){
  const visible=sections.filter(section=>section&&section.text!==undefined&&section.text!=='');
  if(!visible.length)return null;
  return <div className="tool-exchange">{visible.map(section=><section className="tool-code-section" key={section.id} data-section={section.id}>
    <ToolCodeCell title={ui(section.title)} language={section.language||undefined} code={String(section.text)} codeTagClassName="[unicode-bidi:plaintext]" codeTagProps={section.error?{className:'text-danger'}:undefined}/>
  </section>)}</div>;
}
