import React from 'react';
import {DuetBubble} from './duet-bubble.jsx';
import {Markdown} from './markdown.jsx';
import {DotWorking} from './dot-working.jsx';
import {dotRows} from './dot-rows.mjs';
import {CompanionEvent} from './call-task.jsx';
import {Question} from './question.jsx';
import {ToolWidget} from './tool-widgets.jsx';
import {formatInterfaceMessage,ui} from './localization.mjs';

function Reply({row,appear,reduced,files,onAction}) {
  return <DuetBubble messageID={row.item.id} text={row.item.text} appear={appear} reduced={reduced}
    className="dot-reply" data-message-id={row.item.id} data-above={row.above} data-below={row.below}>
    <Markdown surface="duet" messageID={row.item.id} text={row.item.text} streaming={!!row.live} files={files} onAction={onAction}/>
  </DuetBubble>;
}

// The chat and code timelines do not own Duet rows. Preserve the native
// identity of questions, widgets, downloads and selections at each boundary.
export function DotThread({segments,snapshot,turnID,active,phase,arrivals,files,onAction,children}) {
  const rows=dotRows(segments,active,phase);
  return <div className="assistant-turn dot-thread" data-message="" tabIndex={-1} aria-label={ui('助手回复')}>
    {rows.map(row=>{
      const {item,key}=row;
      switch(row.kind){
        case 'work':return <DotWorking key={key} row={row} snapshot={snapshot} turnID={turnID} files={files}/>;
        case 'question':return <Question key={key} item={item} onAction={onAction}
          pending={snapshot.questions?.find(q=>q.itemID===item.id)} answers={snapshot.answers?.[item.id]}/>;
        case 'widget':return <ToolWidget key={key} item={item} onAction={onAction} reduced={snapshot.reducedMotion}/>;
        case 'assistant':return <Reply key={key} row={row} files={snapshot.linkFiles||files} onAction={onAction}
          appear={arrivals?.has('reply:'+item.id)} reduced={snapshot.reducedMotion}/>;
        case 'notice':return item.eventKind?<CompanionEvent item={item} key={key}/>:
          <div className="turn-notice" key={key}>{formatInterfaceMessage({defaultMessage:item.text})}</div>;
        default:return null;
      }
    })}
    {children}
  </div>;
}
