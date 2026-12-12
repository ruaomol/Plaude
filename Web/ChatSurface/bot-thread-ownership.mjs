// Presentation-only action lifetime. A→B→A is a new visit, even though the
// canonical id string is again A; old timers and retired controls stay inert.
import {HistoryCache} from './history-cache.mjs';
export class BotThreadHistoryCache extends HistoryCache {
 update(snapshot){
  const owner=[snapshot.profile||'',snapshot.intelligentSurfaceID||''].join('\0');
  if(this.owner!==owner){this.owner=owner;this.entries.clear();}
  return super.update(snapshot);
 }
}
export function botThreadScope(snapshot={}) {
 return [snapshot.profile||'',snapshot.sessionID||snapshot.roomID||'',snapshot.room?snapshot.roomRevision||'':'',snapshot.renderToken||'',snapshot.intelligentSurfaceID||''].join('\0');
}
export class BotThreadActionScope {
 update(key){if(!this.current||this.current.key!==key)this.current={key};return this.current;}
 bind(token,onAction,sessionID,envelope={}){return(action,value='',extra={})=>{if(this.current===token)onAction?.(action,value,{...extra,...envelope,sessionID});};}
 valid(token){return this.current===token;}
 retire(){this.current=null;}
}
