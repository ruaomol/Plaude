// Native snapshots remain the source of truth. Preserve row identities across
// visits so React Activity can retain the original parsed message subtrees.
export class HistoryCache {
  constructor(limit=3,budget=24*1024*1024){this.limit=limit;this.budget=budget;this.entries=new Map();}
  update(snapshot){
    if(Array.isArray(snapshot.evictSessions)){
      for(const evicted of snapshot.evictSessions)this.entries.delete(evicted);
    }
    const id=snapshot.sessionID||'pending',previous=this.entries.get(id),old=previous?.rows||new Map(),rows=new Map();
    if(snapshot.partialItems){
      for(const item of snapshot.items||[])old.set(item.id,item);
      for(const key of snapshot.itemOrder||[])if(old.has(key))rows.set(key,old.get(key));
    } else for(const item of snapshot.items||[]){
      const existing=old.get(item.id);rows.set(item.id,existing&&JSON.stringify(existing)===JSON.stringify(item)?existing:item);
    }
    const metadata={...snapshot,items:undefined,itemOrder:undefined,partialItems:undefined};
    const signature=JSON.stringify(metadata);
    const items=[...rows.values()];
    const value=previous?.signature===signature&&items.length===previous.snapshot.items.length&&items.every((item,i)=>item===previous.snapshot.items[i])?previous.snapshot:{...snapshot,sessionID:id,items};
    const bytes=value.items.reduce((n,item)=>n+JSON.stringify(item).length*2,0);
    this.entries.delete(id);this.entries.set(id,{rows,snapshot:value,bytes,signature});
    let total=[...this.entries.values()].reduce((n,e)=>n+e.bytes,0);
    while(this.entries.size>1&&(this.entries.size>this.limit||total>this.budget)){const oldest=this.entries.keys().next().value;total-=this.entries.get(oldest).bytes;this.entries.delete(oldest);}
    return {selected:id,snapshots:[...this.entries.values()].map(e=>e.snapshot)};
  }
}
