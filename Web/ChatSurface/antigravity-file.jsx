import React from 'react';
import {AntigravitySymbol} from './antigravity-symbol.jsx';
import {antigravityFileIcon,antigravityFileIconURL,antigravityFileParts} from './antigravity-file.mjs';

export function AntigravityFileIcon({path,directory}) {
  const file=antigravityFileParts(path);
  if(!file)return null;
  const icon=antigravityFileIcon(file.name,directory);
  const src=antigravityFileIconURL(icon);
  return <span className="ag-file-icon" aria-hidden="true">
    {src?<img src={src} alt="" width="16" height="16" draggable={false} data-ag-file-icon={icon}/>:<AntigravitySymbol name="description"/>}
  </span>;
}

export function AntigravityFile({path,startLine,endLine,directory,onOpen,className='',label,title}) {
  const file=antigravityFileParts(path,startLine,endLine);
  if(!file)return null;
  const body=<>
    <AntigravityFileIcon path={path} directory={directory}/>
    <span className="ag-file-name">{label??file.name}{label==null&&!directory&&file.range&&<span className="ag-file-range">{file.range}</span>}</span>
  </>;
  const props={className:['ag-file-link',className].filter(Boolean).join(' '),title,'data-ag-file':''};
  return onOpen?<button type="button" {...props} onClick={onOpen}>{body}</button>:<span {...props}>{body}</span>;
}
