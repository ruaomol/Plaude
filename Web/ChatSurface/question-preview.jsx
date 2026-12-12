import React from 'react';
import {Js as Dialog} from '@reference/sidebar-ui';
// Optional model-authored previews stay in an opaque, script-free document.
// These are host surfaces; selection, form state and choreography are original.
export function NativeQuestionPreview({html,onExpand}){
 if(!html)return null;
 const content='<!doctype html><meta http-equiv="Content-Security-Policy" content="default-src &#39;none&#39;; style-src &#39;unsafe-inline&#39;; img-src data:;"><style>body{margin:0;font-family:system-ui}*{box-sizing:border-box}</style>'+html;
 return <div className="relative h-full min-h-32 overflow-hidden rounded-lg border"><iframe title="Preview" sandbox="" referrerPolicy="no-referrer" srcDoc={content} className="h-full w-full border-0"/>{onExpand&&<button className="absolute inset-0" aria-label="Expand preview" onClick={()=>onExpand(html)}/>}</div>;
}
export function NativeQuestionPreviewDialog({expanded,onClose}){return <Dialog.Root open={Boolean(expanded)} onOpenChange={open=>{if(!open)onClose();}}><Dialog.Popup size="lg"><Dialog.Header>{expanded?.title}</Dialog.Header><div className="h-96"><NativeQuestionPreview html={expanded?.content}/></div></Dialog.Popup></Dialog.Root>;}
