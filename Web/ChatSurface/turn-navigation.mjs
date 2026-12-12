// Anchors always refer to the real user turn, never a generated outline.
export function turnNavigationItems(turns) {
 return turns.filter(turn=>turn.user).map((turn,index)=>{
  const summary=turn.response?.find(item=>item.kind==='assistant'&&item.text?.trim())?.text?.replace(/\s+/g,' ').trim().slice(0,180);
  return {id:turn.id,index:index+1,label:(turn.user.text||'').replace(/\s+/g,' ').trim().slice(0,180)||'附件消息',...(summary?{summary}:{})};
 });
}
export function turnPreviewTitle(label) {
 if(label==='附件消息')return label;
 return label.replace(/^第\s*\d+\s*轮(?:[：:]\s*|\s+)/,'');
}
export function clampTurnPreviewCenter(anchorY, viewportTop, viewportHeight, cardHeight, gutter=12) {
 const min=viewportTop+cardHeight/2+gutter,max=viewportTop+viewportHeight-cardHeight/2-gutter;
 return min>max?viewportTop+viewportHeight/2:Math.max(min,Math.min(max,anchorY));
}
export function readingTurn(anchors,top,inset=56) {
 let id=anchors[0]?.id||null;
 for(const anchor of anchors){if(anchor.top>top+inset)break;id=anchor.id;}
 return id;
}

export function turnNavigationWindow(items,center=0,limit=13) {
 const count=Math.min(Math.max(1,limit),items.length);
 const start=Math.max(0,Math.min(items.length-count,Math.floor(center)-Math.floor(count/2)));
 return {start,items:items.slice(start,start+count)};
}
