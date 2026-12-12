export function boundedSelectionHistory(history) {
  const result=history.slice(-8);
  while(result.length&&result.reduce((sum,row)=>sum+row.content.length,0)>24000)result.splice(0,2);
  return result;
}

// Markdown blockquotes are the persisted wire format for native quote chips.
// Parsing the standard syntax also keeps copy/edit/replay completely lossless.
export function splitQuotedMessage(text='') {
  const lines=text.split('\n'),quotes=[];let index=0;
  while(index<lines.length&&/^> ?/.test(lines[index])) {
    const quote=[];
    while(index<lines.length&&/^> ?/.test(lines[index]))quote.push(lines[index++].replace(/^> ?/,''));
    quotes.push(quote.join('\n'));
    if(lines[index]===''){let next=index;while(lines[next]==='')next++;index=next;}
  }
  return quotes.length?{quotes,text:lines.slice(index).join('\n')}:{quotes:[],text};
}

export function readTranscriptSelection(sessionID) {
  const selection=window.getSelection();
  if(!selection||selection.isCollapsed||selection.rangeCount!==1||!selection.toString().trim())return null;
  const range=selection.getRangeAt(0),element=node=>node?.nodeType===1?node:node?.parentElement;
  const start=element(range.startContainer),end=element(range.endContainer);
  const source=start?.closest('.reference-prose-host');
  if(!source||source!==end?.closest('.reference-prose-host')||source.closest('textarea,input,[contenteditable=true],button'))return null;
  if(source.closest('[data-session]')?.dataset.session!==sessionID)return null;
  const turn=source.closest('[data-turn-id]');if(!turn)return null;
  const text=selection.toString();
  if(text.length>16000)return null;
  const rects=[...range.getClientRects()].filter(r=>r.width>0&&r.height>0);if(!rects.length)return null;
  const forward=selection.focusNode===range.endContainer&&selection.focusOffset===range.endOffset;
  const rect=forward?rects.at(-1):rects[0];
  return {text,turnID:turn.dataset.turnId,sourceRole:source.closest('.user-message')?'user':'assistant',range:range.cloneRange(),source,
    anchor:{left:rect.left,top:rect.top,bottom:rect.bottom,width:rect.width}};
}

// A retained browser selection survives dragging a link, file or image. Only a
// pointer gesture that starts in the selected prose and changes the range may
// reveal its toolbar. Keyboard and accessibility selection keep their own path.
export class TranscriptSelectionIntent {
  constructor(){this.pointer=null;this.gate=null;}
  begin(source,selection,pointerID){
    this.pointer={source,before:selectionIdentity(selection),pointerID,cancelled:false,changed:false};
    this.gate=this.pointer;
  }
  changed(selection){if(this.pointer&&!sameSelection(this.pointer.before,selectionIdentity(selection)))this.pointer.changed=true;}
  end(pointerID){
    if(!this.pointer||this.pointer.pointerID!==pointerID)return false;
    this.pointer=null;return true;
  }
  cancel(){if(this.gate)this.gate.cancelled=true;else this.gate={cancelled:true};this.pointer=null;}
  keyboard(){this.pointer=null;this.gate=null;}
  accepts(selected){
    if(this.pointer||!selected)return false;
    const gate=this.gate;
    return !gate||!gate.cancelled&&gate.source===selected.source&&(gate.changed||!sameSelection(gate.before,rangeIdentity(selected.range)));
  }
}
function rangeIdentity(range){return range?{start:range.startContainer,startOffset:range.startOffset,end:range.endContainer,endOffset:range.endOffset}:null;}
export function selectionIdentity(selection){return selection?.rangeCount===1&&!selection.isCollapsed?rangeIdentity(selection.getRangeAt(0)):null;}
function sameSelection(a,b){return a===b||Boolean(a&&b&&a.start===b.start&&a.startOffset===b.startOffset&&a.end===b.end&&a.endOffset===b.endOffset);}
