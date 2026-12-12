import {useLayoutEffect,useRef} from 'react';

// Both panels stay mounted when closed. Only animate the original artwork,
// never the disclosure layout, text, drag handle, or scroll container.
export function usePanelArtworkMotion({presented,reducedMotion},selector,animate) {
  const root=useRef(null);
  useLayoutEffect(()=>{
    const panel=root.current;
    if(!panel||presented===false||reducedMotion)return;
    const media=matchMedia('(prefers-reduced-motion: reduce)');
    const active=new Map();
    function cancel(node) {
      active.get(node)?.forEach(effect=>effect.cancel());
      active.delete(node);
    }
    function play(node,entering) {
      if(active.has(node)||node.closest('[inert],[hidden],[data-closed]')||!panel.contains(node))return;
      const effects=[];
      function move(part,keyframes,duration,delay=0,timing={}) {
        if(!part)return;
        const effect=part.animate(keyframes,{id:'panel-art',duration,delay,fill:'backwards',easing:'ease-in-out',...timing});
        effects.push(effect);
      }
      animate(node,move,entering);
      if(!effects.length)return;
      active.set(node,effects);
      Promise.allSettled(effects.map(effect=>effect.finished)).then(()=>{
        if(active.get(node)===effects)active.delete(node);
      });
    }
    function replay(event) {
      const target=event.target.closest('button')||event.target.closest(selector);
      if(!target||target.contains(event.relatedTarget)||target.matches(':disabled,[aria-disabled=true]'))return;
      const art=target.matches(selector)?target:target.querySelector(selector);
      if(art)play(art,false);
    }
    // Original disclosures may either keep an inert subtree or mount on open.
    // Wait for the actual visible variant, including after a light/dark swap.
    const visible=new IntersectionObserver(entries=>{
      for(const {target,isIntersecting,intersectionRatio} of entries){
        if(isIntersecting&&intersectionRatio>=0.45)play(target,true);
        else cancel(target);
      }
    },{threshold:0.45});
    function observe(node,add) {
      if(node.nodeType!==Node.ELEMENT_NODE)return;
      const visit=art=>{
        if(add)visible.observe(art);
        else {visible.unobserve(art);cancel(art);}
      };
      if(node.matches(selector))visit(node);
      node.querySelectorAll(selector).forEach(visit);
    }
    const changes=new MutationObserver(records=>{
      for(const record of records){
        record.removedNodes.forEach(node=>observe(node,false));
        record.addedNodes.forEach(node=>observe(node,true));
      }
    });
    function stop() {
      visible.disconnect();
      visible.takeRecords();
      changes.disconnect();
      panel.removeEventListener('pointerover',replay);
      panel.removeEventListener('focusin',replay);
      for(const node of active.keys())cancel(node);
    }
    function sync() {
      stop();
      if(document.hidden||media.matches)return;
      observe(panel,true);
      changes.observe(panel,{childList:true,subtree:true});
      panel.addEventListener('pointerover',replay);
      panel.addEventListener('focusin',replay);
    }
    sync();
    document.addEventListener('visibilitychange',sync);
    media.addEventListener('change',sync);
    return ()=>{
      document.removeEventListener('visibilitychange',sync);
      media.removeEventListener('change',sync);
      stop();
    };
  },[presented,reducedMotion,selector,animate]);
  return root;
}
