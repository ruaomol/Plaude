// Host geometry after a manual move. CDS retains the surface, focus and portal;
// automatic anchor collision is used only until the user takes ownership.
const clamp=(value,min,max)=>Math.min(Math.max(value,min),Math.max(min,max));
export function selectionBounds(width,height,bottomInset=0) {
  const left=Math.min(12,width/4),top=Math.min(12,height/4);
  const right=Math.max(left+1,width-left),bottom=Math.max(top+1,height-Math.max(0,bottomInset)-top);
  return {left,top,right,bottom,width:right-left,height:bottom-top};
}
export function fitSelectionRect(rect,bounds) {
  const width=clamp(rect.width,Math.min(280,bounds.width),bounds.width);
  const height=rect.height==null?undefined:clamp(rect.height,Math.min(224,bounds.height),bounds.height);
  return {x:clamp(rect.x,bounds.left,bounds.right-width),y:clamp(rect.y,bounds.top,bounds.bottom-(height??Math.min(rect.measuredHeight??224,bounds.height))),width,...height!=null?{height}:{}};
}
export function resizeSelectionRect(rect,edge,dx,dy,bounds) {
  const minWidth=Math.min(280,bounds.width),minHeight=Math.min(224,bounds.height);
  let left=rect.x,right=rect.x+rect.width,top=rect.y,bottom=rect.y+rect.height;
  if(edge.includes('w'))left=clamp(left+dx,bounds.left,right-minWidth);
  if(edge.includes('e'))right=clamp(right+dx,left+minWidth,bounds.right);
  if(edge.includes('n'))top=clamp(top+dy,bounds.top,bottom-minHeight);
  if(edge.includes('s'))bottom=clamp(bottom+dy,top+minHeight,bounds.bottom);
  return fitSelectionRect({x:left,y:top,width:right-left,height:bottom-top},bounds);
}
