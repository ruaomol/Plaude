// Use the same desktop component in the hero, the pinned feature tour and each narrow layout.
const PlaudeTour = (() => {
  const day = [
    {
      label: "对话",
      title: "边聊，边算一算",
      body: "周末有 500 元预算。拖动餐费滑块，看看还能留多少钱给别的安排。"
    },
    {
      label: "代码",
      title: "在项目里改代码",
      body: "让 Plaude 找出草稿丢失的原因。看看它改了哪几行，再运行测试。"
    },
    {
      label: "协作",
      title: "和 AI 同事分工",
      body: "把发布说明和上线检查分给两位同事，在一个群聊里跟进进度。"
    },
    {
      label: "技能",
      title: "把笔记变成周报",
      body: "选一个技能，把会议笔记整理成文档，或把开支明细做成一张表。"
    }
  ];
  const desktop = matchMedia("(min-width:981px)");
  const reduce = matchMedia("(prefers-reduced-motion: reduce)");
  const $ = s => document.querySelector(s);
  const jump = (i, instant = false) => {
    const items = document.querySelectorAll(desktop.matches ? "#copies .cblock" : "#narrow .n-case");
    items[i]?.scrollIntoView({ block: desktop.matches ? "center" : "start", behavior: instant || reduce.matches ? "instant" : "smooth" });
  };
  function start() {
    const stage = $("#stage"), track = $("#track"), slot = $("#hero-slot"), rail = $("#rail");
    const copy = d => `<div class="cin"><span>${d.label}</span><h2>${d.title}</h2><p>${d.body}</p></div>`;
    day.forEach((d, i) => {
      rail.insertAdjacentHTML("beforeend", `<button aria-label="${d.label} ${d.title.replace("\n", "")}"><i></i>${d.label}</button>`);
      rail.lastElementChild.onclick = () => jump(i);
      $("#copies").insertAdjacentHTML("beforeend", `<div class="cblock">${copy(d)}</div>`);
      $("#narrow").insertAdjacentHTML("beforeend", `<div class="n-case">${copy(d)}<div class="n-demo"></div></div>`);
    });
    const sections = [...document.querySelectorAll("#copies .cblock")];
    const engine = MacDemo.mount(stage, 0, "hero");
    let narrowReady = false, current = -2, frame = 0;
    const ink = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    ink.classList.add("ink");
    ink.setAttribute("aria-hidden", "true");
    ink.setAttribute("viewBox", "55 0 1180 280");
    ink.innerHTML = `<path d="${Presentation.path}" fill="none" stroke="currentColor" stroke-width="8" stroke-linecap="round" pathLength="100"/>`;
    $("#day").prepend(ink);
    Presentation.ground();
    const update = () => {
      frame = 0;
      if (!desktop.matches) return;
      const inset = parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop);
      const mid = (innerHeight + inset) / 2;
      const size = sections[0].getBoundingClientRect();
      const progress = (mid - size.top) / size.height;
      const index = Math.min(day.length - 1, Math.max(-1, Math.floor(progress)));
      const inView = progress > -0.35 && progress < day.length + 0.35;
      rail.classList.toggle("present", inView);
      rail.inert = !inView;
      if (index !== current) {
        for (const [i, section] of sections.entries()) {
          const selected = i === Math.max(index, 0);
          section.classList.toggle("on", selected);
          rail.children[i].setAttribute("aria-current", String(selected));
        }
        if (index >= 0) engine.show(index, "scene");
        if (index === -1 && current >= 0) engine.show(0);
        current = index;
      }
      ink.style.opacity = String(Math.min(1, Math.max(0, (day.length - progress) * 2)));
      const t = Math.min(1, Math.max(0, (progress + 0.35) * 1.7));
      ink.style.setProperty("--offset", reduce.matches ? "0" : String(73 * (1 - t)));
      if (!reduce.matches) ink.style.translate = `0 ${(Math.sin(progress * 2.1) * 34).toFixed(1)}px`;
    };
    const request = () => { if (!frame) frame = requestAnimationFrame(update); };
    function place() {
      if (!desktop.matches) {
        if (stage.parentElement !== slot) { slot.append(stage); if (current >= 0) engine.show(0); }
        if (!narrowReady) {
          document.querySelectorAll(".n-demo").forEach((el, i) => MacDemo.mount(el, i));
          narrowReady = true;
        }
        current = -2;
        return;
      }
      if (stage.parentElement !== track) track.append(stage);
      const hero = $(".HeroIllustration__media").getBoundingClientRect();
      const tour = $("#tour").getBoundingClientRect();
      track.style.top = Math.max(0, hero.top - tour.top + Math.min(0, (hero.height - stage.offsetHeight) / 2)) + "px";
      request();
    }
    const resize = new ResizeObserver(() => requestAnimationFrame(place));
    [$("#heroIllustration"), stage, $(".HeroIllustration__media")].forEach(el => resize.observe(el));
    window.addEventListener("resize", place);
    desktop.addEventListener("change", place);
    window.addEventListener("scroll", request, { passive: true });
    place();
    const followLink = (instant) => {
      const index = ["#chat", "#code", "#bot", "#skills"].indexOf(location.hash);
      if (index !== -1) jump(index, instant);
    };
    window.addEventListener("hashchange", () => followLink(false));
    window.addEventListener("load", () => requestAnimationFrame(() => followLink(true)));
  }
  return { day, jump, start };
})();
