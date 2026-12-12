import React from 'react';
import paths from './antigravity-symbols.json' with {type:'json'};

// Antigravity Hub 2.34.0 ships these paths in the $Ma registry and TerminalSquareIcon.
export function AntigravitySymbol({name,size=16,className}) {
  const glyph=paths[name];
  if(!glyph)return null;
  const vector=typeof glyph==='string'?{viewBox:'0 -960 960 960',paths:[{d:glyph}]}:glyph;
  return <svg className={className} data-ag-symbol={name} viewBox={vector.viewBox} width={size} height={size}
    fill="currentColor" aria-hidden="true" focusable="false">
    {vector.paths.map(path=><path key={path.d} {...path}/>)}
  </svg>;
}
