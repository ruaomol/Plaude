import React,{useId,useMemo} from 'react';
import illustrations from '@workspace/illustrations';

// WebKit rasterizes filtered SVG background images at the intrinsic 1x size.
// Keep the pinned vectors/filters, but paint them in the document's Retina SVG
// surface. Scope fragment IDs because all three light/dark pairs share a DOM.
function Vector({source,width,height,id,kind}) {
 const markup=useMemo(()=>source.replace(/\bid="([^"]+)"/g,(_,value)=>`id="${id}-${value}"`).replace(/url\(#([^)]+)\)/g,(_,value)=>`url(#${id}-${value})`),[source,id]);
 return <span className="workspace-illustration" data-panel-art={kind} style={{width,height}} dangerouslySetInnerHTML={{__html:markup}}/>;
}
export function NativeEmptyArtwork({src,darkSrc,width,height}) {
 const id=useId().replace(/[^a-zA-Z0-9]/g,'');
 const kind=src.match(/session-(progress|artifacts|context)\.svg$/)?.[1];
 return <>{[[src,'dark:hidden','light'],[darkSrc,'hidden dark:block','dark']].map(([url,className,tone])=>
  <div key={tone} aria-hidden="true" className={className} style={{width,height}}>
   <Vector kind={kind} source={illustrations[url.split('/').pop()]} width={width} height={height} id={`empty-${id}-${tone}`}/>
  </div>)}</>;
}

// The light and dark drawings use different clip groups. Their top-level
// groups and paths describe the same marks in both pinned variants.
export function animateActivityArtwork(art,move,entering) {
 const svg=art.querySelector('svg');
 if(!svg)return;
 const groups=svg.querySelectorAll(':scope > g');
 const delay=entering?({progress:90,artifacts:250,context:410}[art.dataset.panelArt]??0):0;
 switch(art.dataset.panelArt) {
  case 'progress':
   groups.forEach((step,index)=>{
    const start=delay+index*245;
    move(step,{transform:['scale(1)','scale(.92)','scale(1.065)','scale(1)']},450,start);
    const drawn='inset(0 0% 0 0)',empty='inset(0 100% 0 0)';
    move(step.querySelector('path'),entering?{clipPath:[empty,drawn]}:{clipPath:[drawn,empty,drawn],offset:[0,.31,1]},
      entering?260:385,entering?start+85:start);
   });
   break;
  case 'artifacts':
   svg.querySelectorAll(':scope > g > path').forEach((bar,index)=>{
    const rise=['scaleY(.16)','scaleY(1.12)','scaleY(1)'];
    move(bar,entering?{transform:rise,offset:[0,.68,1]}:{transform:['scaleY(1)',...rise],offset:[0,.3,.76,1]},
      entering?525:665,delay+index*105);
   });
   break;
  case 'context':
   groups.forEach((sheet,index)=>{
    if(index<2)move(sheet,{transform:['translateY(0)','translateY(-2.6px)','translateY(0)']},445,delay+index*120);
    else move(sheet,{transform:['translate(0,0)','translate(7px,10px) rotate(4deg)','translate(-1px,0) rotate(-2deg)','translate(0,0)'],
       offset:[0,.4,.78,1]},835,delay+185);
   });
   break;
 }
}
