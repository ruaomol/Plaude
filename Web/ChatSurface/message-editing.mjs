export const canSaveMessageEdit=(original,text,disabled=false)=>!disabled&&text!==original&&text.trim().length>0;

// shared-frame Bm/Rm/Um: WebKit may end composition before dispatching Enter.
// In that 500ms window, wait for a real paragraph/line-break before saving.
export class MessageEditKeys {
  constructor(){this.composedAt=-1e8;this.cleanup=null;}
  compositionEnd(timeStamp){this.composedAt=timeStamp;}
  dispose(){this.cleanup?.();this.cleanup=null;}
  handle(event,{save,cancel,canSave,appleWebKit=false}){
    const native=event.nativeEvent||event;
    const composing=native.isComposing||native.keyCode===229;
    if(event.key!=='Enter'||event.shiftKey||event.altKey||composing)this.composedAt=-1e8;
    if(composing)return;
    if(event.key==='Escape'){event.preventDefault();event.stopPropagation();cancel();return;}
    if(event.key!=='Enter'||event.shiftKey||event.altKey)return;
    const recent=appleWebKit&&Math.abs(native.timeStamp-this.composedAt)<500;
    this.composedAt=-1e8;
    if(recent&&!event.metaKey&&!event.ctrlKey){
      this.dispose();const target=event.currentTarget;
      const types=['beforeinput','keydown','keyup','compositionstart','focusout'];
      const next=e=>{this.dispose();if(e.type==='beforeinput'&&['insertParagraph','insertLineBreak'].includes(e.inputType)){e.preventDefault();if(canSave())save();}};
      this.cleanup=()=>types.forEach(type=>target.removeEventListener(type,next,{capture:true}));
      types.forEach(type=>target.addEventListener(type,next,{capture:true}));return;
    }
    event.preventDefault();if(canSave())save();
  }
}
