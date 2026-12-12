import {createHoverComponent} from 'coopanion:parts';
const tools=document.getElementById('tools');
let snapshot={generation:'',cursor:null,body:{left:0,right:0,top:0,bottom:0},enabled:false,actions:[]};
const post=(action,value='')=>window.webkit?.messageHandlers?.petTools?.postMessage({action,value,generation:snapshot.generation});
const inBody=p=>p&&p.x>=snapshot.body.left&&p.x<=snapshot.body.right&&p.y>=snapshot.body.top&&p.y<=snapshot.body.bottom;
const nativeAction=id=>post('action',id);
const actions=Object.fromEntries(['chat','dictation','voice','capture','history','main','sound'].map(id=>[id,{run:()=>nativeAction(id)}]));
const component=createHoverComponent({tools,menu:{hidden:true},body:{hit:inBody},at:()=>({pressing:false,busy:!snapshot.enabled}),
  environment:{matchMedia:query=>({get matches(){return snapshot.reducedMotion===true||window.matchMedia(query).matches;}})},
  prefs:{hoverButtons:[]},sizer:{active:false},overWheel:()=>false,overSizer:()=>false,clicksPass:()=>!snapshot.enabled,
  sfx:{tick:()=>post('sound','tick')},ACTIONS:actions,available:id=>!!actions[id],
  drawAction(button,id){
    const action=snapshot.actions.find(a=>a.id===id);if(!action)return;
    button.title=action.title;button.setAttribute('aria-label',action.title);
    const icon=button.querySelector('.ic');
    if(icon.textContent!==action.glyph)icon.textContent=action.glyph;
    button.classList.toggle('on',action.on===true);
  },refreshButtons:()=>{},wireVoiceTool:button=>button.addEventListener('click',()=>nativeAction('voice')),
  placeTools:()=>{tools.style.left='10px';tools.style.top='10px';tools.style.setProperty('--dx',snapshot.leftSide?'16px':'-16px');}
});
window.plaudePetToolsUpdate=value=>{
  snapshot=value;
  document.documentElement.dataset.theme=value.dark?'dark':'light';
  document.documentElement.dataset.skin=value.skin||'plaude';
  document.documentElement.dataset.reducedMotion=String(value.reducedMotion);
  component.update({...value,prefs:{hoverButtons:value.actions.map(a=>a.id)}});
  component.follow(component.over(value.cursor||{x:-1e5,y:-1e5}),()=>{tools.style.left='10px';tools.style.top='10px';tools.style.setProperty('--dx',value.leftSide?'16px':'-16px');});
  post('visibility',!tools.hidden?'shown':'hidden');
};
window.plaudePetToolsSuspend=()=>component.hide();
tools.addEventListener('pointermove',()=>post('hover','true'));
tools.addEventListener('pointerleave',()=>post('hover','false'));
tools.addEventListener('pointerover',e=>{if(e.target.closest('button'))post('sound','tick');});
post('ready');
