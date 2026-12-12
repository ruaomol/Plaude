// Only top-level, explicitly tagged assistant fences opt into OpenUI. Everything
// else (including quoted examples and ordinary code) keeps the reference parser.
export const MAX_PROGRAM_BYTES=96*1024;
export function splitIntelligentContent(text='',streaming=false){
  const lines=text.split('\n'),parts=[];let offset=0,start=0,fence=null,block=0;
  for(let i=0;i<lines.length;i++){
    const line=lines[i].replace(/\r$/,''),end=offset+lines[i].length+(i<lines.length-1?1:0);
    if(!fence){
      const open=/^ {0,3}(`{3,}|~{3,})([^`]*)$/.exec(line);
      if(open){
        const language=open[2].trim();
        fence={char:open[1][0],length:open[1].length,interactive:/^(openui|openui-lang)$/.test(language),start:offset,body:i+1,index:block};
        if(fence.interactive){if(offset>start)parts.push({kind:'markdown',text:text.slice(start,offset)});block++;}
      }
    }else if(new RegExp('^ {0,3}'+fence.char+'{'+fence.length+',}\\s*$').test(line)){
      if(fence.interactive){parts.push({kind:'intelligent',index:fence.index,program:lines.slice(fence.body,i).map(x=>x.replace(/\r$/,'')).join('\n'),closed:true});start=end;}
      fence=null;
    }
    offset=end;
  }
  if(fence?.interactive){
    parts.push({kind:'intelligent',index:fence.index,program:lines.slice(fence.body).map(x=>x.replace(/\r$/,'')).join('\n'),closed:false});start=text.length;
  }
  let tail=text.slice(start);
  // Hold an incomplete opening tag for this token, without delaying normal prose.
  if(streaming&&(!fence||fence.body===lines.length)){const match=/(?:^|\n) {0,3}(?:`{3,}|~{3,})([a-z-]*)$/.exec(tail);if(match&&(!match[1]||['openui','openui-lang'].some(x=>x.startsWith(match[1]))))tail=tail.slice(0,match.index);}
  if(tail)parts.push({kind:'markdown',text:tail});
  return parts;
}

export function safeUIState(value){
  let nodes=0;
  const visit=(v,depth)=>{
    if(++nodes>4096||depth>12)return false;
    if(v===null||typeof v==='boolean')return true;
    if(typeof v==='number')return Number.isFinite(v);
    if(typeof v==='string')return v.length<=16384;
    if(Array.isArray(v))return v.length<=1024&&v.every(x=>visit(x,depth+1));
    if(v&&typeof v==='object'&&Object.getPrototypeOf(v)===Object.prototype)return Object.entries(v).every(([k,x])=>k.length<=160&&!['__proto__','constructor','prototype'].includes(k)&&visit(x,depth+1));
    return false;
  };
  if(!value||Array.isArray(value)||typeof value!=='object'||!visit(value,0))return null;
  try{return new TextEncoder().encode(JSON.stringify(value)).length<=64*1024?value:null;}catch{return null;}
}
