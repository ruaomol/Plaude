import React from 'react';
import {Icon} from '../reference-compat.jsx';
import glyphs from '@reference/glyphs';
// Product glyphs use the same bundled anthropicons as the surrounding answer.
const aliases={'map-pin':'Location','chevron-left':'CaretLeft','chevron-right':'CaretRight','chevron-down':'CaretDown','chevron-up':'CaretUp','arrow-up-right':'ArrowUpRight','check-circle':'CheckCircle','circle':'Circle','rotate-ccw':'ArrowCounterClockwise','trash-2':'Trash','plus':'Add','minus':'Minus','copy':'Copy','check':'Check','x':'X','info':'Info','search':'Search','clock':'Clock','play':'Play','pause':'Pause'};
export function Glyph({name,size=18,className}){
  if(typeof name!=='string')return null;
  const key=name.replace(/([a-z0-9])([A-Z])/g,'$1-$2').replace(/[ _]/g,'-').toLowerCase();
  const mapped=aliases[key]||key.split('-').map(x=>x[0]?.toUpperCase()+x.slice(1)).join('');
  if(!glyphs[mapped])return null;
  return <span className={className}><Icon name={mapped} customSize={size}/></span>;
}
