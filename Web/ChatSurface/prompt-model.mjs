// Prompt text remains plain catalog data. Neither search nor preview evaluates it.
export function filterPrompts(entries,{query='',tag='all'}={}){
 const words=query.trim().normalize('NFKC').toLocaleLowerCase().split(/\s+/).filter(Boolean);
 return entries.filter(entry=>(tag==='all'||entry.tags?.includes(tag))&&words.every(word=>[entry.title,entry.prompt,entry.negativePrompt,entry.author,entry.description,entry.model,...(entry.tags||[])].filter(Boolean).join(' ').normalize('NFKC').toLocaleLowerCase().includes(word)));
}
export function promptTags(entries){
 const counts=new Map();for(const entry of entries)for(const tag of new Set(entry.tags||[]))counts.set(tag,(counts.get(tag)||0)+1);
 return [...counts].map(([tag,count])=>({tag,count})).sort((a,b)=>b.count-a.count||a.tag.localeCompare(b.tag));
}
export function promptMedia(path){
 return typeof path==='string'&&/^(?:posters|images)\/[a-zA-Z0-9_-]+\.(?:jpg|jpeg|png|webp)$/.test(path)?'plaude-chat://prompts/'+path:undefined;
}
export const promptImages=entry=>(entry.images?.length?entry.images:[entry.poster]).map(promptMedia).filter(Boolean);

// Same viewport/world relationship as Folia's PosterWall. The source camera
// hooks consume this function; only our embedded viewport replaces its window.
export const promptWorldBounds=(camera,viewport)=>({left:-camera.x/camera.scale,top:-camera.y/camera.scale,right:(viewport.width-camera.x)/camera.scale,bottom:(viewport.height-camera.y)/camera.scale});
export const promptWallScale=width=>width<640?.52:width<1100?.64:.76;
