// Visual input only. The owning Claude/native control keeps every click,
// keyboard action and navigation; figures never dispatch application actions.
export function attachBotInteraction(host, changed) {
 const control=host.closest?.('[data-bot-interaction]')||host.closest?.('button,[role="button"],a')||host;
 const state={hovered:false,focused:false,pressed:false,dragging:false,velocity:{x:0,y:0}};
 let origin,last;
 const enabled=()=>!control.disabled&&control.getAttribute('aria-disabled')!=='true'&&!control.hasAttribute('data-disabled')&&!host.closest?.('[inert]');
 const notify=()=>changed(state);
 const release=()=>{state.pressed=false;state.dragging=false;state.velocity={x:0,y:0};origin=last=null;};
 const point=e=>({x:Number.isFinite(e.clientX)?e.clientX:0,y:Number.isFinite(e.clientY)?e.clientY:0,t:Number.isFinite(e.timeStamp)?e.timeStamp:performance.now()});
 const enter=event=>{if(enabled()&&event.pointerType!=='touch'){state.hovered=true;notify();}};
 const leave=()=>{state.hovered=false;state.pointer=null;release();notify();};
 const down=e=>{if(!enabled()||e.button!=null&&e.button!==0)return;state.pressed=true;origin=last=point(e);notify();};
 const move=e=>{
  if(!enabled()){leave();return;}
  if(e.pointerType==='touch')return;
  const p=point(e),r=host.getBoundingClientRect();
  state.pointer={x:(p.x-r.x-r.width/2)/Math.max(1,r.width/2),y:(p.y-r.y-r.height/2)/Math.max(1,r.height/2),active:true};
  if(state.pressed&&origin&&last){
   state.dragging=Math.hypot(p.x-origin.x,p.y-origin.y)>4;
   const dt=Math.max(1/240,Math.min(.08,(p.t-last.t)/1000||1/60)),clamp=v=>Math.max(-1,Math.min(1,v));
   state.velocity=state.dragging?{x:clamp((p.x-last.x)/dt/900),y:clamp((last.y-p.y)/dt/900)}:{x:0,y:0};
   last=p;
  }
  notify();
 };
 const up=()=>{release();notify();};
 const focus=()=>{if(enabled()){state.focused=true;notify();}};
 const blur=e=>{if(e.relatedTarget&&control.contains(e.relatedTarget))return;state.focused=false;release();notify();};
 const keydown=e=>{if(enabled()&&!e.repeat&&(e.key===' '||e.key==='Enter')){state.pressed=true;notify();}};
 const keyup=e=>{if(e.key===' '||e.key==='Enter')up();};
 const events={pointerenter:enter,pointerleave:leave,pointerdown:down,pointermove:move,pointerup:up,pointercancel:up,lostpointercapture:up,dragstart:up,focusin:focus,focusout:blur,keydown,keyup};
 for(const [name,listener]of Object.entries(events))control.addEventListener(name,listener);
 return {state,refresh(){if(!enabled()&&(state.hovered||state.focused||state.pressed||state.dragging)){state.focused=false;leave();}},destroy(){for(const [name,listener]of Object.entries(events))control.removeEventListener(name,listener);release();}};
}
