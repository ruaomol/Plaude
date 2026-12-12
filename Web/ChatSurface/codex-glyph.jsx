import React from 'react';
import glyphs from '../../Resources/Reference/CodexTranscript/ICONS.json';

export function CodexGlyph({name,size=16}) {
  const glyph=glyphs[name];
  if(!glyph)return null;
  return <svg data-codex-icon={name} aria-hidden="true" focusable="false" className="codex-glyph"
    width={size} height={size} viewBox={glyph.viewBox} fill={glyph.fill}>
    {glyph.paths.map((path,index)=><path key={index} {...path}/>)}
  </svg>;
}
