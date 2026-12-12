// Shared by the hover controller and its geometry regressions.
export function previewURL(value) {
  try {
    const url=new URL(value);
    if(!['https:','http:'].includes(url.protocol)||!url.hostname||url.username||url.password)return null;
    url.hash='';
    return url.href;
  } catch {return null;}
}

export function previewPosition(anchor,size,viewport) {
  const margin=12,gap=10,width=Math.min(420,Math.max(0,viewport.width-margin*2));
  const below=viewport.height-anchor.bottom-gap-margin,above=anchor.top-gap-margin;
  const placement=below>=size.height||below>=above?'bottom':'top';
  const maxHeight=Math.max(0,placement==='bottom'?below:above);
  const height=Math.min(size.height,maxHeight);
  return {left:Math.max(margin,Math.min(anchor.left,viewport.width-width-margin)),
    top:placement==='bottom'?anchor.bottom+gap:anchor.top-gap-height,width,maxHeight,placement};
}
