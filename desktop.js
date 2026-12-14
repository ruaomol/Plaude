// A self-contained Mac walkthrough. No bridge, accounts, project access or model calls.
const MacDemo = (() => {
  "use strict";
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const glyphs = {"Add": 57345, "Archive": 57352, "ArrowLeft": 57356, "ArrowRight": 57360, "ArrowUp": 57363, "Artifacts": 57367, "CaretDown": 57383, "CaretRight": 57386, "CaretUp": 57387, "Chat": 57393, "ChatAdd": 57394, "Chats": 57401, "Check": 57403, "CheckCircle": 57404, "Clock": 57411, "Code": 57416, "CoffeeCup": 57420, "Edit": 57444, "File": 57452, "Folder": 57458, "Laptop": 57491, "Pause": 57531, "Play": 57537, "Search": 57555, "Settings": 57558, "Shuffle": 57564, "Sidebar": 57565, "Users": 57606, "X": 57615, "ArrowCounterClockwise": 57630};
  const icon = key => `<i aria-hidden="true" class="glyph">${String.fromCodePoint(glyphs[key])}</i>`;
  const avatar = (part = 'none') => `<img class="avatar" src="assets/mac/${part}.png" alt="">`;
  const mark = `<button class="spark" aria-label="和标记打个招呼" data-action="spark"></button>`;
  const bot = `<svg class="bot-mode" viewBox="0 0 20 20" fill="none" aria-hidden="true">
    <path class="bot-mode-shell" d="M5.8 3.45C8.15 2.55 11.9 2.6 14.15 3.65c1.85.85 2.75 3.15 2.6 6.05-.15 3.3-1.05 5.7-3.05 6.55-2.1.9-5.75.8-7.9-.2-1.9-.9-2.65-3.05-2.55-5.95.1-3.2.65-5.8 2.55-6.65Z" stroke="currentColor" stroke-width="1.4"/>
    <g class="bot-mode-eyes" stroke="currentColor" stroke-width="1.65" stroke-linecap="round"><path d="M7.5 8.4v2.8M12.5 8.4v2.8"/></g>
  </svg>`;
  const modes = ['对话', 'Code', 'Bot'];
  const samples = [
    {name:"周末小计划", mode:0, question:"周末有 500 元，做个能调整的预算表吧。", lead:"先留 80 元给交通，餐费你来定。"},
    {name:"修复会话草稿", mode:1, question:"切换会话时，帮我保留没发出的草稿。", lead:"草稿已经按会话保存。切回来时，会恢复原来的内容。"},
    {name:"新版本发布", mode:2, question:"一起准备周五的发布说明和检查清单。", lead:"两位同事都交回了结果，点开可以分开看。"},
    {name:"Pi 技能", mode:0},
    {name:"更新说明文档", mode:1, question:"把启动命令加进 README。", lead:"我会在「快速开始」下添加一条命令。"}
  ];
  const btn = (action, body, extra="") => `<button data-action="${action}" ${extra}>${body}</button>`;
  const row = (name, key, action) => btn(action, icon(key) + name);
  const htmlFor = (index) => {
    switch(index){
      case 0: return `<div class="panel budget"><strong>周末预算</strong>
       <label>餐费 <output>150 元</output><input type="range" min="0" max="420" step="10" value="150" aria-label="餐费"></label>
       <div>还剩 <b>270 元</b>${btn('reset','重置')}</div></div>`;
      case 1: return `<div class="panel diff">
        <button data-action="diff" class="diff-toggle" aria-expanded="true">${icon("File")}<strong>Composer.swift</strong><span>+2　−1</span>${icon("CaretDown")}</button>
        <code class="minus">− draft = ""</code><code>+ drafts[id] = draft</code><code>+ draft = drafts[nextID] ?? ""</code>
        ${btn("test",icon("Play")+" 运行测试")}</div>`;
      case 2: return `<div class="team">
        ${btn("report:0",avatar("beanie")+"<span><strong>研究搭档</strong><small>发布说明 · 已完成</small></span>"+icon("CaretRight"))}
        ${btn("report:1",avatar("flower")+"<span><strong>网页搭档</strong><small>发布检查 · 已完成</small></span>"+icon("CaretRight"))}
        </div><div class="report"></div>`;
      case 4:return `<div class="panel permission"><strong>允许编辑 README.md 吗？</strong>
        <code>+ npm run dev</code><div>${btn("reject","拒绝")}${btn("allow","允许一次",'class="yes"')}</div></div>`;
    }
  };
  function mount(host, initial = 0, variant = 'story'){
    const root = document.createElement("div");
    root.className = 'demo';
    root.setAttribute("role","group");
    root.setAttribute("aria-label","Plaude Mac 交互演示，使用示例数据");
    const controls = [icon('Chats'),icon('Code'),bot].map((item,i)=>btn("mode:"+i, item,
      `aria-label="${modes[i]}" data-tip="${modes[i]}"`)).join("");
    root.innerHTML=`<div class="wallpaper"></div>
      <div class="mac"><div class="chrome"><div class="lights" aria-hidden="true"><i></i><i></i><i></i></div>
        ${btn("fold",icon("Sidebar"),'aria-label="切换侧栏"')}<div class="modes" role="group" aria-label="工作模式">${controls}</div>
        </div>
        <div class="sidebar"></div><div class="workbench"></div><div class="mac-overlay" hidden></div>
      </div>
      <div class="transport"><span>Mac 交互演示</span><i></i>${btn("replay",icon("ArrowCounterClockwise")+"重播")}
        ${btn('pause', icon('Pause'),'aria-label="暂停演示"')}</div>`;
    host.append(root);
    const $ = selector=> root.querySelector(selector);
    const board=$(".workbench"), side=$(".sidebar"), overlay=$(".mac-overlay");
    const pause=$('[data-action=pause]');
    let index, model="选择模型", phase, seen=false, visible=false, timer, due, remaining, task, paused=false;
    let selectedSkill = 2;
    const isWelcome=variant==="welcome";
    // Keep one pending cue so off-screen demos can resume without replaying missed steps.
    function cancel(){
      clearTimeout(timer); timer=null; task=null;
      pause.hidden=true;
    }
    function sync(){
      const running=visible&&!document.hidden&&!paused&&!motion.matches&&!document.querySelector('dialog[open]');
      root.classList.toggle('still',!running);
      if(!task) return;
      if(!running && timer!=null){
        clearTimeout(timer); timer=null;
        remaining=Math.max(0,due-performance.now());
      }
      if(running && timer==null){
        due=performance.now()+remaining;
        timer=setTimeout(()=>{const next=task; cancel(); next();},remaining);
      }
    }
    function playState(stop){
      paused=stop;
      pause.innerHTML=icon(stop?'Play':'Pause');
      pause.setAttribute("aria-label",stop?"继续演示":"暂停演示");
      sync();
    }
    function cue(delay, next){
      cancel();
      task=next; remaining=delay; pause.hidden=false; sync();
    }
    function nav(){
      const {mode}=samples[index];
      root.dataset.mode=mode;
      if (root.dataset.example !== String(index)) {
        root.dataset.example = index;
        root.dispatchEvent(new CustomEvent("examplechange",{detail:index}));
      }
      root.style.setProperty('--mode',mode);
      root.querySelectorAll(".modes button").forEach((el,i)=>el.setAttribute("aria-pressed", String(i===mode)));
      const history = samples.slice(0,3).map((s,i)=>btn("case:"+i,icon(['Chat','Code','Users'][i])+s.name,
        i===index && phase!=="home"?'class="current"':"")).join("");
      const contents=mode===2?`<div class="team-side">${btn("home",icon("Add"),'aria-label="新建协作"')}
        ${btn("case:2",avatar(),'aria-label="协作"')}${btn("person:0",avatar('beanie'),'aria-label="研究搭档"')}
        ${btn("person:1",avatar("flower"),'aria-label="网页搭档"')}</div>`:
        `${row("新建","ChatAdd","home")}${row("搜索","Search","search")}
        ${mode===0?row("项目","Archive","projects")+row("产物","Artifacts","files")+row("定时任务","Clock","schedule"):""}
        ${row("自定义","Settings","case:3")}<small>会话</small>${history}
        <div class="account">${btn("model",'<img src="assets/mac/official-spark.svg" alt=""> Plaude'+icon("CaretDown"))}</div>`;
      if(side.innerHTML!==contents) side.innerHTML=contents;
    }
    function composer(home){
      return `<div class="composer">
        ${home?btn("send",`<span>${samples[index].question}</span>`,'class="sample" aria-label="发送示例问题"'):
        btn("home","开始新对话…",'class="blank"')}
        <div>${btn("files",icon("Add"),'aria-label="添加示例附件"')}
        ${samples[index].mode===2?btn('team',icon('Shuffle')+'协作 '+icon('CaretUp')):btn("model",model+icon("CaretDown"),'class="model"')}
        ${btn(home?"send":"home",icon(home?"ArrowUp":"ChatAdd"),`class="send" aria-label="${home?"发送":"新建对话"}"`)}</div>
        </div>`;
    }
    function home(auto){
      phase="home";
      nav();
      const mode=samples[index].mode;
      board.innerHTML=`<div class="home pane"><div class="greeting">
        ${mode===2?avatar():mark}${["一起答疑解惑。","程风破浪，行间见光。","先对齐一下，今天干啥？"][mode]}</div>
        ${mode===1?'<div class="project">'+icon("Laptop")+' Local　 '+icon('Folder')+' Plaude</div>':""}
        ${composer(true)}
        <div class="suggestions">${mode===2?row("研究搭档","Search","person:0")+row("网页搭档","Code","person:1"):
          row("撰写","Edit","case:4")+row("日常生活","CoffeeCup","case:0")+row("编程","Code","case:1")}</div></div>`;
      if(auto&&!isWelcome) cue(3200,()=>send(true));
    }
    function send(animated){
      phase="result";
      nav();
      const sample=samples[index];
      board.innerHTML=`<div class="thread pane"><div class="topic">${sample.name} ${icon('CaretDown')}</div>
        <div class="transcript"><div class="bubble">${sample.question}</div>
        <div class="answer"></div><div class="turn"></div></div>${composer(false)}</div>`;
      const answer=$('.answer'),turn=$('.turn');
      const finish=()=>{
        turn.innerHTML=mark;
        answer.insertAdjacentHTML("beforeend",htmlFor(index));
      };
      const respond=()=>{
        answer.innerHTML=`<p>${sample.lead}</p>`;
        if(animated) cue(650,finish); else finish();
      };
      if(animated){
        turn.innerHTML='<span class="activity"></span>';
        cue(850,respond);
      }else respond();
    }
    function catalog(){
      phase="catalog";
      nav();
      const skill=PiSkills[selectedSkill];
      board.innerHTML=`<div class="catalog pane"><strong>自定义</strong>
        <div class="category">Skills <span>我的</span></div>
        <div class="skills-list">${PiSkills.slice(0,3).map(({icon,name},i)=>btn("skill:"+i,icon+name,
         `aria-pressed="${i===selectedSkill}"`)).join("")}</div>
        <div class="skill-detail panel">${skill.icon}<strong>${skill.name}</strong> · ${skill.id}<p>${skill.info}</p>
        ${btn("trial","试用", 'class="yes"')}</div></div>`;
    }
    function trial(sent=false){
      const skill=PiSkills[selectedSkill];
      phase="trial";
      if(!sent){
        board.innerHTML=`<div class="home pane"><div class="greeting">${mark}一起答疑解惑。</div>
          <div class="composer"><div class="trial-label">${skill.icon}${skill.name}</div>
          <div class="trial-draft">${skill.prompt}</div>
          <div>${btn("case:3","返回技能库")}${btn("submit",icon('ArrowUp'),'class="send" aria-label="发送技能示例"')}</div></div></div>`;
        return;
      }
      board.innerHTML=`<div class="thread pane"><div class="topic">${skill.name}</div><div class="transcript"><div class="bubble">${skill.prompt}</div>
      <div class="answer"><p>${skill.answer}</p><div class="panel">${icon("File")} ${skill.file}</div></div><div class="turn">${mark}</div></div>
      ${btn("case:3","返回技能库")}</div>`;
    }
    function show(next, kind='auto'){
      cancel(); overlay.hidden=true; playState(false);
      index=next;
      const auto=(kind==='auto'||kind==='scene')&&!motion.matches;
      if(index===3) return catalog();
      if(kind==="home"||(isWelcome&&kind==="auto")||(kind==="auto"&&variant==="hero"&&next===0)) home(auto);
      else send(auto);
    }
    function sheet(title,body){
      overlay.hidden=false;
      overlay.innerHTML=`<div class="sheet" role="group"><div><strong>${title}</strong>${btn("close",icon("X"),'aria-label="关闭面板"')}</div>${body}</div>`;
      $('[data-action=close]').focus({preventScroll:true});
    }
    function budget(value){
      const box=$('.budget');
      box.querySelector('input').value=value;
      box.querySelector('output').textContent=value+' 元';
      box.querySelector('b').textContent=(420-value)+' 元';
    }
    function report(which){
      const output=$('.report');
      output.textContent=which===0?"研究搭档 · 本周新增了草稿恢复和快捷搜索。":"网页搭档 · 已检查导航、安装指南和窄屏排版。";
      const scroller=$(".transcript"); scroller.scrollTop=scroller.scrollHeight;
    }
    function handle(action){
      const [key,value]=action.split(":");
      if(key==="pause") return playState(!paused);
      if(key==="replay") return show(index);
      if(key==="fold") return root.classList.toggle("folded");
      if(key==="spark"){
        const spark=$(".spark");
        if(!motion.matches){
          spark.classList.remove("tickle"); void spark.offsetWidth;
          spark.classList.add("tickle");
          spark.onanimationend=()=>spark.classList.remove("tickle");
        }
        return;
      }
      if(key==="close"){overlay.hidden=true;return;}
      if(key==="mode") return show(Number(value));
      if(key==="case") return show(Number(value),"result");
      if(key==="home") return show(samples[index].mode,"home");
      if(key==="send"){cancel(); playState(false); return send(!motion.matches);}
      if(key==="diff"){
        const toggle=$(".diff-toggle");
        const open=toggle.getAttribute('aria-expanded')==="true";
        toggle.setAttribute('aria-expanded',String(!open));
        root.querySelectorAll(".diff code").forEach(el=>el.hidden=open);
      }
      if(key==="test"){
        const b=$('[data-action=test]');
        b.disabled=true; b.innerHTML=icon('CheckCircle')+" 3 项测试通过";
      }
      if(key==="reset") budget(150);
      if(key==="allow"||key==="reject"){
        const approved=key==="allow";
        $('.permission').innerHTML=`<strong>${approved?'已更新 README.md':'已拒绝，文件保持原样'}</strong>${btn('case:4','再试一次')}`;
      }
      if(key==="report") report(Number(value));
      if(key==="person"){show(2,"result");report(Number(value));}
      if(key==="skill"){selectedSkill=Number(value);catalog();}
      if(key==="trial") trial();
      if(key==="submit") trial(true);
      if(key==="model") sheet("选择模型",['默认模型','快速模型','推理模型'].map((m,i)=>btn('choose:'+i,m+(model===m?' ✓':''))).join("")+'<small>示例选项，仅在此窗口生效</small>');
      if(key==="choose"){
        model=['默认模型','快速模型','推理模型'][Number(value)];
        overlay.hidden=true;
        if($('.model')) $('.model').innerHTML=model+icon("CaretDown");
      }
      if(key==='team')sheet("选择同事",btn('person:0',avatar('beanie')+'研究搭档')+btn('person:1',avatar('flower')+'网页搭档'));
      if(key==='projects')sheet('项目',row("Plaude","Folder","case:1"));
      if(key==='files')sheet("示例文件",row("周末预算表","File","case:0")+row("README.md","File","case:4"));
      if(key==='schedule')sheet("定时任务",'<p>每周五 16:00 · 整理本周发布说明</p>'+row("查看协作结果","Users","case:2"));
      if(key==='search'){
        sheet("搜索会话",'<input placeholder="搜索…" aria-label="搜索演示会话">'+samples.map((s,i)=>btn('case:'+i,s.name)).join('')+'<small hidden>没有相关会话</small>');
        const input=$('.sheet input');
        input.focus({preventScroll:true});
        input.oninput=()=>{
          const results=[...overlay.querySelectorAll('[data-action^="case:"]')];
          for(const el of results)el.hidden=!el.textContent.toLowerCase().includes(input.value.trim().toLowerCase());
          $('.sheet small').hidden=results.some(el=>!el.hidden);
        };
      }
    }
    root.onclick=event=>{
      const action=event.target.closest('[data-action]')?.dataset.action;
      if(event.target===overlay)overlay.hidden=true;
      if(!action)return;
      if(phase==="home"&&!['spark','replay','pause','send','fold'].includes(action))cancel();
      handle(action);
    };
    root.oninput=e=>{if(e.target.type==="range")budget(Number(e.target.value))};
    root.onkeydown=event=>{
      if(event.key==='Escape')overlay.hidden=true;
      if(!event.target.closest('.modes')||!['ArrowRight','ArrowLeft'].includes(event.key))return;
      event.preventDefault();
      const mode=(samples[index].mode+(event.key==='ArrowRight'?1:2))%3;
      show(mode);
      root.querySelectorAll('.modes button')[mode].focus({preventScroll:true});
    };
    new IntersectionObserver(([entry])=>{
      visible=entry.isIntersecting;
      if(visible&&!seen){seen=true;if(index===undefined)show(initial);}
      sync();
    },{threshold:0.05}).observe(root);
    document.addEventListener('visibilitychange',sync);
    new MutationObserver(sync).observe(document.body,{subtree:true,attributes:true,attributeFilter:['open']});
    motion.addEventListener("change",()=>{ if(seen) show(index); });
    return {show,root};
  }
  return {mount};
})();
