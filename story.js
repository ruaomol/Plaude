// Use the same desktop component in the hero, the pinned feature tour and each narrow layout.
const PlaudeTour = (() => {
  const day = [
    {label:"对话",title:"一段对话，\n一张能用的预算表",body:"像在 Claude 里一样，从侧栏新建对话，在输入框里说出需求。Plaude 可以把控件直接放进回答。拖动餐费滑块，看看周末还剩多少预算。"},
    {label:"代码",title:"改了什么，\n在 Code 里看清楚",body:"选好本机项目，告诉 Plaude 问题出在哪里。它读代码、改文件，你可以展开差异，逐行看哪些内容被替换，再检查测试结果。"},
    {label:"协作",title:"让 AI 同事\n分头做事",body:"切到 Bot，把准备发版的任务交给团队。研究搭档整理说明，网页搭档检查页面。在同一个窗口里，点开两位同事各自的结果。"},
    {label:"技能",title:"让 Pi 技能\n接手专业工作",body:"打开「自定义」里的 Skills，选一项技能试用。比如选「演示文稿」，一条示例要求就会填进新对话。确认后再发送，看看 Plaude 会怎样整理这份调研。"}
  ];
  const desktop=matchMedia("(min-width:981px)");
  const reduce=matchMedia("(prefers-reduced-motion: reduce)");
  const $=s=>document.querySelector(s);
  const jump=i=>{
    const items=document.querySelectorAll(desktop.matches?"#copies .cblock":"#narrow .n-case");
    items[i]?.scrollIntoView({block:desktop.matches?"center":"start",behavior:reduce.matches?"instant":"smooth"});
  };
  function start(){
    const stage=$('#stage'), track=$('#track'), slot=$('#hero-slot'), rail=$('#rail');
    const copy=d=>`<div class="cin"><span>${d.label}</span><h2>${d.title}</h2><p>${d.body}</p></div>`;
    day.forEach((d,i)=>{
      rail.insertAdjacentHTML("beforeend",`<button aria-label="${d.label} ${d.title.replace('\n','')}"><i></i>${d.label}</button>`);
      rail.lastElementChild.onclick=()=>jump(i);
      $("#copies").insertAdjacentHTML('beforeend',`<div class="cblock">${copy(d)}</div>`);
      $("#narrow").insertAdjacentHTML('beforeend',`<div class="n-case">${copy(d)}<div class="n-demo"></div></div>`);
    });
    const sections=[...document.querySelectorAll('#copies .cblock')];
    const engine=MacDemo.mount(stage,0,"hero");
    MacDemo.mount($('#approval'),4);
    MacDemo.mount($('#welcome'),0,"welcome");
    let narrowReady=false, current=-2, frame=0;
    const ink=document.createElementNS("http://www.w3.org/2000/svg","svg");
    ink.classList.add('ink');
    ink.setAttribute('aria-hidden','true');
    ink.setAttribute('viewBox','55 0 1180 280');
    ink.innerHTML=`<path d="${Presentation.path}" fill="none" stroke="currentColor" stroke-width="8" stroke-linecap="round" pathLength="100"/>`;
    $("#day").prepend(ink);
    Presentation.ground();
    const update=()=>{
      frame=0;
      if(!desktop.matches)return;
      const inset=parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop);
      const mid=(innerHeight+inset)/2;
      const size=sections[0].getBoundingClientRect();
      const progress=(mid-size.top)/size.height;
      const index=Math.min(day.length-1,Math.max(-1,Math.floor(progress)));
      const inView=progress>-.35 && progress<day.length+.35;
      rail.classList.toggle("present",inView);
      rail.inert=!inView;
      if(index!==current){
        for(const [i,section] of sections.entries()){
          const selected=i===Math.max(index,0);
          section.classList.toggle("on",selected);
          rail.children[i].setAttribute("aria-current",String(selected));
        }
        if(index>=0)engine.show(index,"scene");
        if(index===-1&&current>=0)engine.show(0);
        current=index;
      }
      ink.style.opacity=String(Math.min(1,Math.max(0,(day.length-progress)*2)));
      const t=Math.min(1,Math.max(0,(progress+0.35)*1.7));
      ink.style.setProperty('--offset',reduce.matches?"0":String(73*(1-t)));
      if(!reduce.matches)ink.style.translate=`0 ${(Math.sin(progress*2.1)*34).toFixed(1)}px`;
    };
    const request=()=>{if(!frame)frame=requestAnimationFrame(update);};
    function place(){
      if(!desktop.matches){
        if(stage.parentElement!==slot){slot.append(stage);if(current>=0)engine.show(0);}
        if(!narrowReady){
          document.querySelectorAll('.n-demo').forEach((el,i)=>MacDemo.mount(el,i));
          narrowReady=true;
        }
        current=-2;
        return;
      }
      if(stage.parentElement!==track)track.append(stage);
      // The layout slot and sticky track share the same width. Measure only when
      // geometry changes, so the hero and timeline have no cross-fade or duplicate UI.
      const hero=$('.HeroIllustration__media').getBoundingClientRect();
      const tour=$('#tour').getBoundingClientRect();
      track.style.top=Math.max(0,hero.top-tour.top+Math.min(0,(hero.height-stage.offsetHeight)/2))+"px";
      request();
    }
    const resize=new ResizeObserver(()=>requestAnimationFrame(place));
    [$('#heroIllustration'),stage,$('.HeroIllustration__media')].forEach(el=>resize.observe(el));
    window.addEventListener("resize",place);
    desktop.addEventListener("change",place);
    window.addEventListener("scroll",request,{passive:true});
    place();
  }
  return {day,jump,start};
})();
