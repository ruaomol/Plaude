export function friendlyRoomMentions(text,bots=[]) {
 const names=new Map(bots.map(bot=>[bot.id.toLowerCase(),bot.name]));
 // The whole handle must match. Replacing @a before @a-team would rewrite
 // another member's name and leave a misleading partial mention on screen.
 return text.replace(/(?<![A-Za-z0-9./_%+\-])@([A-Za-z0-9][A-Za-z0-9._:-]*)/g,(raw,handle)=>{
  const name=names.get(handle.toLowerCase());
  return name?'@'+name:raw;
 });
}

// Operate on parsed text only. Code, links, math and raw HTML are never changed.
// Ambiguous names cannot choose an identity; a canonical @profile still can.
export function botMentionParts(text,bots=[],excludeID='',explicitOnly=false) {
 const aliases=new Map();
 const lookup=name=>explicitOnly?name.toLowerCase():name;
 for(const bot of bots)if(bot.name){
  const alias=lookup(bot.name);
  aliases.set(alias,aliases.has(alias)&&aliases.get(alias)!==bot.id?null:bot.id);
 }
 for(const bot of bots)if(bot.id)aliases.set(lookup(bot.id),bot.id);
 const names=[...aliases.keys()].filter(name=>aliases.get(name)).sort((a,b)=>b.length-a.length);
 if(!names.length)return[{text}];
 const pattern=new RegExp((explicitOnly?'@':'@?')+'(?:'+names.map(n=>n.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')).join('|')+')',explicitOnly?'giu':'gu'),parts=[];let end=0;
 for(const match of String(text).matchAll(pattern)){
  const raw=match[0],name=raw.replace(/^@/,''),before=text[match.index-1]||'',after=text[match.index+raw.length]||'';
  if(!raw.startsWith('@')&&/[\p{L}\p{N}_]/u.test(before)&&/^[\x00-\x7F]/.test(name))continue;
  if((explicitOnly?/[A-Za-z0-9._:-]/u:/[\p{L}\p{N}_-]/u).test(after)&&/^[\x00-\x7F]/.test(name))continue;
  if(explicitOnly&&/[A-Za-z0-9./_%+\-]/u.test(before))continue;
  if(match.index>end)parts.push({text:text.slice(end,match.index)});
  const id=aliases.get(lookup(name));
  const friendly=bots.find(b=>b.id===id)?.name||name;
  parts.push(id===excludeID?{text:explicitOnly?'@'+friendly:friendly}:{id,text:name});end=match.index+raw.length;
 }
 if(end<text.length)parts.push({text:text.slice(end)});return parts;
}
export function botMentions({bots=[],excludeID='',explicitOnly=false}={}) {
 return tree=>{
  function visit(parent){
   if(['code','inlineCode','link','linkReference','image','html','math','inlineMath','botMention'].includes(parent.type)||!parent.children)return;
   parent.children=parent.children.flatMap(node=>node.type==='text'?botMentionParts(node.value,bots,excludeID,explicitOnly).map(part=>part.id?{type:'botMention',data:{hName:'bot-mention',hProperties:{botId:part.id}},children:[{type:'text',value:part.text}]}:{type:'text',value:part.text}):(visit(node),[node]));
  }visit(tree);
 };
}
