// Same sheet sequence and seam handoff as PiKit/TurnMarkPlayback.swift.
// The sheets themselves are the locally installed original assets.
export class TurnMarkPlayback {
  constructor(timings,now=0){this.timings=timings;this.began=now;this.mode='spark';this.prefix=[];}
  setMode(next,now){
    if(next===this.mode)return;
    const previous=this.frame(now);this.prefix=[];
    if(this.mode==='spark'&&next==='nodes'&&previous){
      let intro=0;
      if(previous.sheet==='thinkingFast')intro=[0,0,2,3,4,5,6,7,8,9,10,11,12,13,14,14,12,11,10,9,9,7,7,6,6,4,3,2][Math.min(previous.index,27)];
      else if(previous.sheet==='toolCall1'){
        if(previous.index<58){this.prefix.push({sheet:previous.sheet,from:Math.max(48,previous.index),to:58});intro=12;}
        else intro=[8,7,6,6,5,4,4,3,2,2,0,0][Math.min(previous.index-58,11)];
      }else{const timing=this.timings[previous.sheet];if(timing&&(timing.frameCount-previous.index)*timing.speed<=600)this.prefix.push({sheet:previous.sheet,from:previous.index,to:timing.frameCount});}
      if(this.timings.sparkToNodes&&intro<this.timings.sparkToNodes.frameCount)this.prefix.push({sheet:'sparkToNodes',from:intro,to:this.timings.sparkToNodes.frameCount});
    }
    this.mode=next;this.began=now;
  }
  frame(now){
    if(this.mode==='settled')return null;
    let elapsed=Math.max(0,(now-this.began)*1000);
    for(const part of this.prefix){const t=this.timings[part.sheet],duration=(part.to-part.from)*t.speed;if(elapsed<duration)return {sheet:part.sheet,index:part.from+Math.floor(elapsed/t.speed)};elapsed-=duration;}
    const sequence=this.mode==='spark'?['thinkingFast','toolCall1','thinkingFast','toolCall2','thinkingFast','toolCall3']:['nodes3','nodes4'];
    const duration=sequence.reduce((sum,name)=>sum+(this.timings[name]?.frameCount||0)*(this.timings[name]?.speed||0),0);if(!duration)return null;elapsed%=duration;
    for(const sheet of sequence){const t=this.timings[sheet];if(!t)continue;const duration=t.frameCount*t.speed;if(elapsed<duration)return {sheet,index:Math.min(t.frameCount-1,Math.floor(elapsed/t.speed))};elapsed-=duration;}
    return null;
  }
}
