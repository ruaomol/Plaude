// A character belongs to the latest reply of its real actor. Earlier bubbles
// keep their attribution, without leaving a second copy of that character.
export function botAvatarLanes(lanes) {
 const seats=new Map();
 for(const lane of lanes)if(!lane.human&&!lane.system&&lane.actor?.id)seats.set(lane.actor.id,lane.id);
 return seats;
}

// Read layout coordinates, not an arrival animation's temporary transform.
// Scrolling and nested disclosures therefore cannot strand the live avatar.
export function botAvatarPoint(slot,content) {
 if(!slot||!content)return null;
 let node=slot,x=0,y=0;
 while(node&&node!==content){x+=node.offsetLeft||0;y+=node.offsetTop||0;node=node.offsetParent;}
 return node===content?{x,y}:null;
}

export class BotAvatarHandoff {
 target=null;
 moving=false;
 generation=0;
 update(session,lane,point,reduced=false,identity){
  const previous=this.target,initial=!previous||previous.session!==session||previous.identity!==identity;
  const moved=!!previous&&(Math.abs(previous.x-point.x)>.2||Math.abs(previous.y-point.y)>.2);
  if(initial||previous.lane!==lane||moved)this.generation++;
  if(initial||reduced)this.moving=false;
  else if(previous.lane!==lane&&moved)this.moving=true;
  this.target={...point,session,lane,identity,travel:this.moving,generation:this.generation};
  return this.target;
 }
 settle(generation=this.generation){if(generation===this.generation)this.moving=false;}
}
