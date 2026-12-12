import React,{useId,useState} from 'react';
import {AntigravitySymbol} from './antigravity-symbol.jsx';
import {ui} from './localization.mjs';

const standardLabels={
  'allow once':'允许一次',
  'allow this time':'允许一次',
  'allow for this session':'本次会话允许',
  'allow for conversation':'本次会话允许',
  'allow for this conversation':'本次会话允许',
  'allow in project':'在项目中允许',
  'allow in workspace':'在工作区中允许',
  'always allow':'始终允许',
  'allow':'允许',
  'deny':'拒绝',
  'reject':'拒绝',
  'always deny':'始终拒绝'
};
const optionLabel=option=>{
  const label=option.label.toLowerCase();
  return Object.hasOwn(standardLabels,label)?ui(standardLabels[label]):option.label;
};

const requests={
  execute:['terminal','允许运行此命令？'],
  read:['description','允许读取此路径？'],
  edit:['description','允许写入此路径？'],
  delete:['description','允许删除此路径？'],
  move:['description','允许移动此路径？'],
  fetch:['lock','允许读取此网址？']
};

export function AntigravityApprovalCard({prompt,busyID,error,onChoose,disabled:readOnly=false}) {
  const titleID=useId();
  const skip=prompt.options.find(option=>option.kind==='reject_once'||option.kind==='cancel');
  const scopes=prompt.options.filter(option=>option!==skip);
  const choices=skip?[...scopes,skip]:scopes;
  const [selectedID,setSelectedID]=useState(()=>scopes.find(option=>option.kind==='allow_once')?.id);
  const selected=choices.find(option=>option.id===selectedID);
  const disabled=readOnly||busyID!=null;
  const [symbol,question]=Object.hasOwn(requests,prompt.kind)?requests[prompt.kind]:['lock','允许访问此资源？'];

  function handleKeyDown(event) {
    if(disabled||event.nativeEvent.isComposing||event.metaKey||event.ctrlKey||event.altKey)return;
    const key=event.key;
    const radio=event.target.closest('button[role="radio"]');
    if(key==='Escape'&&skip){
      event.preventDefault();
      event.stopPropagation();
      onChoose(skip.id);
      return;
    }
    if(key==='Enter'&&selected&&(radio||event.target===event.currentTarget)){
      event.preventDefault();
      onChoose(selected.id);
      return;
    }
    const rows=[...event.currentTarget.querySelectorAll('button[role="radio"]')];
    const index=rows.indexOf(radio);
    let next;
    if(/^[1-9]$/.test(key))next=Number(key)-1;
    else if(key==='ArrowLeft'||key==='ArrowUp')next=(Math.max(0,index)-1+rows.length)%rows.length;
    else if(key==='ArrowRight'||key==='ArrowDown')next=(index+1)%rows.length;
    else if(key==='Home')next=0;
    else if(key==='End')next=rows.length-1;
    if(rows[next]){
      event.preventDefault();
      setSelectedID(choices[next].id);
      rows[next].focus();
    }
  }

  const scope=(option,index)=><button key={option.id} type="button" className="ag-approval-option" role="radio"
    data-option-id={option.id} aria-checked={option.id===selected?.id} tabIndex={option.id===(selected??choices[0])?.id?0:-1}
    disabled={disabled} onClick={()=>setSelectedID(option.id)} onDoubleClick={()=>onChoose(option.id)}>
    {index<9&&<kbd aria-hidden="true">{index+1}</kbd>}
    <span className="ag-approval-option-label">{option===skip?ui('否'):optionLabel(option)}</span>
  </button>;

  return <section className="ag-takeover-frame" data-antigravity-approval={prompt.id} data-permission-action={prompt.kind}
    aria-labelledby={titleID} aria-busy={busyID!=null} tabIndex={-1} onKeyDown={handleKeyDown}>
    <div className="ag-takeover-card">
      <header className="ag-approval-header">
        <span className="ag-approval-icon" aria-hidden="true">
          <AntigravitySymbol name={symbol}/>
        </span>
        <span id={titleID}>{ui(question)}</span>
      </header>
      <div className="ag-approval-preview">
        {(!prompt.command&&!prompt.path||prompt.context)&&<p className="ag-approval-context">
          {[!prompt.command&&!prompt.path?prompt.title:'',prompt.context].filter(Boolean).join('\n')}
        </p>}
        {(prompt.command||prompt.path)&&<pre className="ag-approval-target">{[prompt.command,prompt.path].filter(Boolean).join('\n')}</pre>}
      </div>
      <div className="ag-approval-scopes" role="radiogroup" aria-label={ui('权限范围')}>
        {scopes.map(scope)}
        <div className="ag-approval-footer">
          {skip&&scope(skip,scopes.length)}
          <div className="ag-approval-actions">
            {skip&&<button type="button" className="ag-approval-skip" data-option-id={skip.id}
              disabled={disabled} onClick={()=>onChoose(skip.id)}>{ui('跳过')}</button>}
            <button type="button" className="ag-approval-submit" data-option-id={selected?.id}
              disabled={disabled||!selected} onClick={()=>selected&&onChoose(selected.id)}>
              {ui('提交')}<span aria-hidden="true">↵</span>
            </button>
          </div>
        </div>
      </div>
      {error&&<p className="ag-approval-error" role="alert">{error}</p>}
    </div>
  </section>;
}
