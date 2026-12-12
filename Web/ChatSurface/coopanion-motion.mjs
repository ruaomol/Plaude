import {createPet} from '../../Resources/Companion/Coopanion/Source/packages/cortico-world-desktop-pet/web/kit/body.js';
import {springSize} from '../../Resources/Companion/Coopanion/Source/packages/cortico-world-desktop-pet/web/swap-motion.js';
import {createBubbleHold} from 'coopanion:parts';
export {springSize,createBubbleHold};

// AppKit owns the hit target and grip; the kit still owns walking, airborne
// integration, swing, collision and landing. Adapt its free-plane release to
// the desktop: a light placement stays put; a flick keeps its actual direction
// and falls to the display floor. No Coo hit circle or scruff changes the grab.
export function createMotion(options){
  let bounds=options.bounds;
  const sounds=[],events=[],el=()=>({setAttribute(){},innerHTML:''});
  const ctl=createPet({petG:el(),shadowEl:el(),fxG:el()},{
    ground:'free',roam:'off',startX:options.x,startY:options.y,
    bounds:()=>bounds,figure:{draw(){},extent:[24,112,232,256],hits:[[128,176,112]],anchors:{bubble:[128,112]}},
    sfx:{play:(name,kind,...args)=>sounds.push({name,kind,args})},onEvent:(kind,detail)=>events.push({kind,...detail})
  });
  ctl.render(false);
  let grip=null,samples=[],lastMovement=0,released={x:0,y:0};
  const record=p=>{
    if(!Number.isFinite(p.t))return;
    const last=samples.at(-1);
    if(last&&p.t<last.t)return;
    if(last&&Math.hypot(p.x-last.x,p.y-last.y)>.1)lastMovement=p.t;
    if(last?.t===p.t)samples.pop();
    samples.push({x:p.x,y:p.y,t:p.t});
    samples=samples.filter(s=>p.t-s.t<=100).slice(-64);
  };
  const velocity=time=>{
    if(samples.length<2||time-lastMovement>=100)return {x:0,y:0};
    // Recent least-squares samples reject event-rate noise and a final tiny
    // segment. An actual pause decays the release instead of replaying a fling.
    let weight=0,t=0,x=0,y=0;
    for(const s of samples){const w=Math.exp((s.t-time)/45);weight+=w;t+=w*(s.t-time)/1000;x+=w*s.x;y+=w*s.y;}
    t/=weight;x/=weight;y/=weight;
    let variance=0,vx=0,vy=0;
    for(const s of samples){const w=Math.exp((s.t-time)/45),dt=(s.t-time)/1000-t;variance+=w*dt*dt;vx+=w*dt*(s.x-x);vy+=w*dt*(s.y-y);}
    if(variance<1e-8)return {x:0,y:0};
    const decay=Math.exp(-Math.max(0,time-lastMovement-16)/30);
    vx=vx/variance*decay;vy=vy/variance*decay;
    const cap=Math.min(1,1800/(Math.hypot(vx,vy)||1));
    return {x:vx*cap,y:vy*cap};
  };
  const heldPoint=()=>({x:grip.x+grip.pointer.x-grip.down.x,y:grip.y+grip.pointer.y-grip.down.y});
  const frame=()=>{
    const p=ctl.pet,xf=p.xf,point=grip?heldPoint():{x:p.x,y:p.fy};
    return {x:point.x,y:point.y,mode:p.mode,moving:ctl.moving,tilt:xf?.rot??0,velocity:released,
      scaleX:(1+p.sq*.7)*(1-.05*p.stretch),scaleY:(1-p.sq)*(1+.09*p.stretch),
      facing:p.facing,phase:p.phase,foot:ctl.toStage(128,256),sounds:sounds.splice(0),events:events.splice(0)};
  };
  return {
    frame,
    step(dt){
      // Retain elapsed time at 30/60/120 Hz and through a dropped frame. Small
      // steps keep the original Euler collision/squash springs stable.
      const elapsed=Number.isFinite(dt)?Math.min(.25,Math.max(0,dt)):0,steps=Math.ceil(elapsed*120);
      for(let i=0;i<steps;i++)ctl.step(elapsed/steps);
      ctl.render(false);return frame();
    },
    walk(x,y){return ctl.walkTo(x,false,'native',y);},
    pointer(type,p){
      if(![p.x,p.y,p.t].every(Number.isFinite))return frame();
      if(type==='down'){
        const hit=ctl.toStage(128,176);
        grip={x:ctl.pet.x,y:ctl.pet.fy,down:{...p},pointer:{...p},offset:{x:hit.x-p.x,y:hit.y-p.y}};
        samples=[];lastMovement=p.t;released={x:0,y:0};record(p);
        ctl.pointerDown({...p,x:hit.x,y:hit.y});
      }else if(grip&&(type==='move'||type==='up')){
        grip.pointer={...p};record(p);
        const mapped={...p,x:p.x+grip.offset.x,y:p.y+grip.offset.y};
        if(type==='move')ctl.pointerMove(mapped);
        else{
          const position=p.position&&[p.position.x,p.position.y].every(Number.isFinite)?p.position:heldPoint();
          const dragging=ctl.pet.mode==='drag';
          released=velocity(p.t);ctl.pointerUp(mapped);
          if(dragging){
            // Use the actual native foot position, after grip compensation.
            // Preserve the kit's live tilt/stretch/squash and its landing mode.
            const pet=ctl.pet,thrown=Math.hypot(released.x,released.y)>=160;
            pet.x=position.x;pet.fy=position.y;pet.gy=thrown?bounds.floorY:position.y;
            pet.vx=thrown?released.x:0;pet.vy=thrown?released.y:0;pet.gvy=0;
            pet.airKind=thrown?'throw':'drop';
          }
          grip=null;
        }
      }else ctl.pointerLeave();
      ctl.render(false);return frame();
    },
    resize(value,dx=0,dy=0){
      bounds=value;
      if(grip){
        grip.x+=dx;grip.y+=dy;
        for(const p of [grip.down,grip.pointer,...samples]){p.x+=dx;p.y+=dy;}
      }
      const dragging=ctl.pet.mode==='drag';ctl.shiftDrag(dx,dy);
      if(!dragging)ctl.pet.x+=dx;
      ctl.pet.fy+=dy;ctl.pet.gy+=dy;
      ctl.resize();ctl.render(false);
    },
    hold(){ctl.stopWalk();ctl.holdRoam(20);},
  };
}
