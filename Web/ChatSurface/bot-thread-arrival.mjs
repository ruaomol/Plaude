// One presentation visit. Restored history and call receipts never replay an
// entrance; only ids admitted after the first usable snapshot may arrive.
export class BotThreadArrival {
 scope=null;seen=new Set();ready=false;
 update(scope,ids,loading=false){
  if(this.scope!==scope){this.scope=scope;this.seen=new Set();this.ready=false;}
  const fresh=new Set();
  for(const id of ids){if(this.ready&&!this.seen.has(id))fresh.add(id);this.seen.add(id);}
  if(!loading)this.ready=true;
  return fresh;
 }
}
