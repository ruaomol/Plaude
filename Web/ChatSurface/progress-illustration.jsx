import React,{useId,useMemo} from 'react';
import light from '../../Resources/Reference/ClaudeUI/runtime/native/Activity/Sidebar/session-progress.svg';
import dark from '../../Resources/Reference/ClaudeUI/runtime/native/Activity/Sidebar/session-progress-dark.svg';

// WebKit rasterizes filtered SVG images at their intrinsic resolution. Inline
// the unchanged, audited artwork so its foreground paints at the display scale.
export function ProgressIllustration({dark:appearance}) {
  const prefix=useId().replace(/[^\w-]/g,'');
  const markup=useMemo(()=>(appearance?dark:light).replace(/(id="|url\(#)([^"\)]+)/g,(_,start,id)=>start+prefix+'-'+id),[appearance,prefix]);
  return <span className="task-progress-illustration" aria-hidden="true" dangerouslySetInnerHTML={{__html:markup}}/>;
}
