export const creativeText=(value,locale='zh-CN')=>typeof value==='string'?value:(value?.[locale==='zh-CN'?'zh':'en']||value?.en||value?.zh||'');
export function filterCreative(entries,{query='',family='all',category='all'}={}){
 const words=query.trim().toLocaleLowerCase().split(/\s+/).filter(Boolean);
 return entries.filter(entry=>(family==='all'||entry.family===family)&&(category==='all'||entry.category===category)&&words.every(word=>[entry.title?.zh,entry.title?.en,entry.description?.zh,entry.description?.en,entry.cardName,entry.styleKey,entry.categoryTitle?.zh,entry.categoryTitle?.en].filter(Boolean).join(' ').toLocaleLowerCase().includes(word)));
}
export function creativeMedia(path){
 return typeof path==='string'&&/^(?:media|posters)\/(?:shotcraft|mg|remocn)\/[a-zA-Z0-9_.-]+\.(?:mp4|jpg|webp|png)$/.test(path)?'plaude-chat://creative/'+path:undefined;
}
