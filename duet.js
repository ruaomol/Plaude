"use strict";
(() => {
  const find = selector => document.querySelector(selector);
  const scenes = [
    ["welcome", 2, "认识 Duet"],
    ["channels", 1, "切换频道"],
    ["chat", 3, "在会话里规划行程"],
    ["tasks", 4, "跟进后台任务"],
    ["make", 5, "打开制作的文件"],
    ["notify", 6, "查看任务提醒"],
  ];
  const overview = find("#duet-overview");
  const experience = find("#duet-experience");
  const title = find("#duet-experience-title");
  const stage = find("#duet-stage");
  const trigger = find("#try-duet");
  const pause = find("#motion");
  const mobile = matchMedia("(max-width:52.124em)");
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const stack = find(".StoryCarousel-stageInner");
  let current = 0, paused = motion.matches, demo, opener = trigger;
  let transition;
  function setView(active) {
    transition?.cancel();
    overview.inert = active;
    overview.classList.toggle("away", active);
    experience.hidden = !active;
    trigger.setAttribute("aria-expanded", String(active));
    for (const {card} of cards) {
      card.lastChild.setAttribute("aria-expanded",String(active && opener === card.lastChild));
    }
    sync();
    if (!motion.matches) {
      // Transforming the inner container re-anchors all six absolute slots.
      // Fade the whole section instead so the cards never leave their grid.
      const incoming = active ? experience : overview;
      transition = incoming.animate({opacity:[0,1]},
        {duration:300, easing:"cubic-bezier(.215,.61,.355,1)"});
    }
    window.scrollTo({top:0,behavior:"instant"});
    const target = active ? title : opener.getClientRects().length ? opener : trigger;
    target.focus({preventScroll:true});
  }

  function open(scene, button) {
    if (!experience.hidden) return;
    opener = button;
    experience.dataset.scene = scene;
    setView(true);
    const options = { controls: find("#duet-playback") };
    if (!demo) demo = DuetDemo.mount(stage, scene, options);
    else demo.show(scene);
  }

  function back() {
    if (experience.hidden) return;
    setView(false);
    demo?.hide();
  }
  document.addEventListener("keydown", e => {
    if (e.key === "Escape" && !e.defaultPrevented && !find(".mast [aria-expanded=true]")) back();
  });
  document.addEventListener("click", e => {
    if (e.target.closest('a[href="#duet-overview"]')) back();
  });

  const cards = scenes.map(([id, slot, label]) => {
    const card = document.createElement("div");
    card.className = "StoryCarousel-card StoryCarousel-slot" + slot;
    card.innerHTML = '<div class="StoryCarousel-background"></div><button type="button" aria-controls="duet-experience"></button>';
    const surface = card.firstChild;
    surface.inert = id !== "chat";
    card.lastChild.setAttribute("aria-label",label);
    card.lastChild.onclick = e => open(id, e.currentTarget);
    stack.append(card);
    return {card, render:DuetDemo.preview(surface,id)};
  });

  function sync() {
    const running = !paused && !document.hidden && experience.hidden;
    cards.forEach(({card,render},i) => {
      card.hidden = mobile.matches && current !== i;
      render(running && !card.hidden);
    });
    find(".StoryCarousel-inlineByline").textContent = scenes[current][2];
    pause.setAttribute("aria-label",paused ? "播放界面动效" : "暂停界面动效");
    pause.setAttribute("aria-pressed",String(paused));
  }
  function select(i) {
    current = (i + scenes.length) % scenes.length;
    sync();
  }
  trigger.onclick = e => open("spotlight", e.currentTarget);
  find("#duet-collapse").onclick = back;
  pause.onclick = () => { paused = !paused; sync(); };
  find("#previous").onclick = () => select(current-1);
  find("#next").onclick = () => select(current+1);
  find(".StoryCarousel-stage").onkeydown = e => {
    if (!mobile.matches || !["ArrowLeft","ArrowRight"].includes(e.key)) return;
    e.preventDefault();
    select(current + (e.key==="ArrowRight" ? 1 : -1));
    cards[current].card.lastChild.focus({preventScroll:true});
  };
  let touch;
  stack.ontouchstart = e => { touch = e.touches[0].clientX; };
  stack.ontouchend = e => {
    const delta = touch - e.changedTouches[0].clientX;
    if (mobile.matches && Math.abs(delta)>45) {
      e.preventDefault();
      select(current + Math.sign(delta));
    }
  };
  document.addEventListener("visibilitychange", sync);
  motion.addEventListener("change", () => { paused = motion.matches; sync(); });
  mobile.addEventListener("change",sync);
  sync();
})();
