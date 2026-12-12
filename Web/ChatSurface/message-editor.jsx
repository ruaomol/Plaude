import {ui} from './localization.mjs';
import React,{useLayoutEffect,useRef,useState} from 'react';
import {Icon} from './reference-compat.jsx';
import {canSaveMessageEdit,MessageEditKeys} from './message-editing.mjs';

// shared-2 UX / cc1aae219 JY: edit inside the original bubble; actions sit below.
export function MessageEditor({item,initialText,disabled,error,onAction}){
  const [text,setText]=useState(initialText??item.text),input=useRef(null),keys=useRef(new MessageEditKeys());
  const canSave=()=>canSaveMessageEdit(item.text,text,disabled);
  const cancel=()=>{if(!disabled)onAction('cancelEdit',item.id);};
  const save=()=>{if(canSave())onAction('saveEdit',item.id,{text});};
  useLayoutEffect(()=>{
    const node=input.current;if(!node)return;
    node.focus({preventScroll:true});node.setSelectionRange(node.value.length,node.value.length);
    node.scrollIntoView({block:'nearest'});
    return()=>keys.current.dispose();
  },[]);
  return <>
    <div className="user-bubble user-edit-bubble">
      <textarea ref={input} rows={1} cols={1} className="user-edit-text" aria-label={ui("编辑消息")} value={text} disabled={disabled}
        onChange={event=>setText(event.target.value)}
        onCompositionEnd={event=>keys.current.compositionEnd(event.nativeEvent.timeStamp)}
        onKeyDown={event=>keys.current.handle(event,{save,cancel,canSave,appleWebKit:/Apple Computer/.test(navigator.vendor)})}/>
      <div className="user-edit-measure" aria-hidden="true">{text+'\u200B'}</div>
    </div>
    <div className="user-edit-actions">
      <span className="user-edit-info" tabIndex={0} role="img" aria-label={ui("关于保存")} title={ui("保存后将从这里生成新回复，原对话保留在原分支。")}><Icon name="Info" customSize={16}/></span>
      <button type="button" className="user-edit-cancel" disabled={disabled} onClick={cancel}>{ui("取消")}</button>
      <button type="button" className="user-edit-save" disabled={!canSave()} onClick={save}>{ui("保存")}</button>
    </div>
    {error&&<div className="user-edit-error" role="alert">{error}</div>}
  </>;
}
