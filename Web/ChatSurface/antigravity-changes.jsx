import React,{useId,useState} from 'react';
import {AntigravitySymbol} from './antigravity-symbol.jsx';
import {ui} from './localization.mjs';
import {splitPath} from './provider-renderer-shared.mjs';

// Hub 2.34.0 TUc, XUc and i5. The original oJa difference glyph is frozen here.
const differencePath='M510-530h60v-80h80v-60H570v-80H510v80H430v60h80v80ZM430-370H650v-60H430v60ZM332.31-220Q302-220 281-241t-21-51.31V-827.69Q260-858 281-879t51.31-21H610L820-690v397.69Q820-262 799-241t-51.31,21H332.31Zm0-60H747.69q4.62,0 8.46-3.85t3.85-8.46V-660L580-840H332.31q-4.62,0-8.46,3.85T320-827.69v535.38q0,4.62 3.85,8.46t8.46,3.85Zm-160,220Q142-60 121-81t-21-51.31V-660h60v527.69q0,4.62 3.85,8.46t8.46,3.85H580v60H172.31ZM320-280q0,0 0-3.85t0-8.46V-827.69q0-4.62 0-8.46t0-3.85v180v367.69q0,4.62 0,8.46t0,3.85Z';

function hasCounts({added,removed}) {
  return Number.isSafeInteger(added)&&added>=0&&Number.isSafeInteger(removed)&&removed>=0;
}

function ChangeCounts({added,removed}) {
  return <span className="ag-changes-counts"><span>+{added}</span><span>-{removed}</span></span>;
}

function ChangePatch({diff}) {
  const body=diff.replace(/^```diff[ \t]*\r?\n([\s\S]*?)\r?\n```[ \t]*(?:\r?\n)?$/i,'$1').replace(/\r?\n$/,'');
  return <pre className="ag-changes-patch"><code>{body.split(/\r?\n/).map((line,index)=>{
    const kind=line.startsWith('+++ ')||line.startsWith('--- ')?'meta':
      line.startsWith('@@ ')?'hunk':line.startsWith('+')?'add':line.startsWith('-')?'del':'context';
    return <span className={'ag-changes-diff-'+kind} key={index}>{line}{'\n'}</span>;
  })}</code></pre>;
}

export function AntigravityChangedFiles({files=[],onOpenFile}) {
  const listID=useId(), reviewID=useId();
  const [open,setOpen]=useState(false);
  const [review,setReview]=useState(null);
  if(!files.length)return null;

  const patches=files.filter(file=>file.diff);
  const shown=review===true?patches:patches.filter(file=>file.id===review);
  const totals=files.every(hasCounts)?files.reduce((sum,file)=>({
    added:sum.added+file.added,removed:sum.removed+file.removed
  }),{added:0,removed:0}):null;

  return <section className="ag-changes" data-ag-changed-files="">
    <div className={'ag-changes-header'+(open||shown.length?' is-open':'')}>
      <button type="button" className="ag-changes-toggle" aria-expanded={open} aria-controls={listID} onClick={()=>setOpen(current=>!current)}>
        <span className="ag-changes-label">{ui('{count} 个文件已更改',{count:files.length})}</span>
        {totals&&<ChangeCounts {...totals}/>}
        <AntigravitySymbol name="chevron_right" size={14} className="ag-changes-chevron"/>
      </button>
      {patches.length>0&&<button type="button" className="ag-changes-review" data-ag-review-changes=""
        aria-expanded={shown.length>0} aria-controls={reviewID} onClick={()=>setReview(current=>current===true?null:true)}>
        <svg viewBox="0 -960 960 960" width="14" height="14" fill="currentColor" data-ag-symbol="difference" aria-hidden="true" focusable="false"><path d={differencePath}/></svg>
        {ui('审查')}
      </button>}
    </div>
    {open&&<ul className={'ag-changes-list'+(shown.length?' has-review':'')} id={listID}>
      {files.map(file=>{
        const {fileName,dirPath}=splitPath(file.path);
        const canOpen=Boolean(file.fileID&&onOpenFile);
        const interactive=Boolean(file.diff||canOpen);
        const Row=interactive?'button':'div';
        const reviewing=review===true||review===file.id;
        return <li key={file.id}>
          <Row className="ag-changes-file" data-ag-change-file={file.id} title={file.path}
            type={interactive?'button':undefined} aria-expanded={file.diff?reviewing:undefined} aria-controls={file.diff?reviewID:undefined}
            onClick={interactive?()=>file.diff?setReview(current=>current===file.id?null:file.id):onOpenFile(file.fileID):undefined}>
            <AntigravitySymbol name="description"/>
            <span className="ag-changes-name">{fileName}</span>
            <span className="ag-changes-directory">{dirPath}</span>
            {hasCounts(file)&&<ChangeCounts added={file.added} removed={file.removed}/>}
          </Row>
        </li>;
      })}
    </ul>}
    {shown.length>0&&<div className="ag-changes-diffs" id={reviewID} tabIndex={0} role="region" aria-label={ui('代码变更')}>
      {shown.map(file=><section className="ag-changes-diff-file" key={file.id}>
        <header>{file.path}</header>
        <ChangePatch diff={file.diff}/>
      </section>)}
    </div>}
  </section>;
}
