"use strict";
(() => {
  const $ = (selector, root = document) => root.querySelector(selector);
  const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
  const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
  const scrollMode = () => (reduceMotion.matches ? "instant" : "smooth");

  if ($("#tour")) {
    PlaudeTour.start();
    Presentation.mountLine({ color: "#faf9f5", play: true });
  }
  if ($("#approval")) MacDemo.mount($("#approval"), 4);
  if ($("#skills-demo")) MacDemo.mount($("#skills-demo"), 3);
  const reveals = new IntersectionObserver(
    (entries) => {
      for (const { target, isIntersecting } of entries) {
        if (!isIntersecting) continue;
        target.classList.add("visible");
        reveals.unobserve(target);
      }
    },
    { rootMargin: "0px 0px -6%" },
  );
  for (const el of $$(".reveal")) {
    [...el.children].forEach((child, i) => child.style.setProperty("--order", i));
    reveals.observe(el);
  }

  const mast = $(".mast");
  const burger = $(".hamburger");
  const pointer = matchMedia("(hover:hover) and (pointer:fine)");
  const groups = $$(".group", mast);
  let active, closeTimer;
  const trigger = (item) => $(":scope > button", item);
  function toggleMenu(group) {
    clearTimeout(closeTimer);
    if (active) trigger(active).setAttribute("aria-expanded", "false");
    active = group;
    if (active) trigger(active).setAttribute("aria-expanded", "true");
  }
  function closeNav() {
    toggleMenu();
    burger.setAttribute("aria-expanded", "false");
    burger.setAttribute("aria-label", "打开导航");
    mast.classList.remove("open");
  }
  burger.onclick = () => {
    if (mast.classList.contains("open")) return closeNav();
    toggleMenu();
    mast.classList.add("open");
    burger.setAttribute("aria-expanded", "true");
    burger.setAttribute("aria-label", "关闭导航");
  };
  for (const group of groups) {
    const button = trigger(group);
    const hoverable = () => pointer.matches && !mast.classList.contains("open") && !group.matches(".explore");
    group.addEventListener("pointerenter", () => {
      if (hoverable()) toggleMenu(group);
    });
    group.addEventListener("pointerleave", () => {
      if (hoverable() && active === group) closeTimer = setTimeout(() => toggleMenu(), 150);
    });
    button.onclick = (event) => {
      if (event.detail && hoverable() && active === group) return;
      if (group.matches(".explore")) closeNavIfMobile();
      toggleMenu(active === group ? null : group);
    };
    group.onkeydown = (event) => {
      if (!["ArrowDown", "ArrowUp"].includes(event.key)) return;
      event.preventDefault();
      toggleMenu(group);
      const links = $$(".popover a,.popover button", group);
      const index = links.indexOf(document.activeElement);
      const next = event.key === "ArrowDown" ? index + 1 : (index <= 0 ? links.length : index) - 1;
      links[next % links.length].focus();
    };
    group.onfocusout = (event) => {
      if (event.relatedTarget && !group.contains(event.relatedTarget) && active === group) toggleMenu();
    };
  }
  function closeNavIfMobile() {
    if (mast.classList.contains("open")) closeNav();
  }
  document.addEventListener("pointerdown", (e) => {
    if (!mast.contains(e.target)) closeNav();
    else if (active && !active.contains(e.target)) toggleMenu();
  });
  document.addEventListener("keydown", (e) => {
    if (e.key !== "Escape") return;
    if (active) {
      trigger(active).focus();
      toggleMenu();
    } else if (mast.classList.contains("open")) {
      closeNav();
      burger.focus();
    }
  });
  mast.addEventListener("click", (e) => {
    if (e.target.closest("a, .popover button, [data-guide]")) closeNav();
  });
  matchMedia("(min-width:1200px)").addEventListener("change", closeNav);

  let noticeTimer;
  function notify(text) {
    const notice = $("#notice");
    (document.querySelector("dialog[open]") || document.body).append(notice);
    notice.textContent = text;
    notice.classList.add("show");
    clearTimeout(noticeTimer);
    noticeTimer = setTimeout(() => notice.classList.remove("show"), 2000);
  }
  async function copy(text) {
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const area = document.createElement("textarea");
      area.value = text;
      (document.querySelector("dialog[open]") || document.body).append(area);
      area.select();
      const copied = document.execCommand("copy");
      area.remove();
      if (!copied) return notify("无法写入剪贴板，请手动复制");
    }
    notify("已复制");
  }
  if ($("#copy-page")) $("#copy-page").onclick = () => {
    const texts = $$("main h1,main h2,main h3,main p,main summary,main .StoryChapter-rail small").filter(el =>
      !el.closest(".demo,#narrow,[hidden]"));
    copy(texts.map(el => el.matches("h1,h2,h3") ? "#".repeat(+el.tagName[1]) + " " + el.innerText : el.innerText).join("\n\n"));
  };
  const sourcePrompt = `请在这台 Mac 上从源码安装 Plaude。请直接执行，完成后告诉我结果。
把 https://github.com/ruaomol/Plaude.git 克隆到新目录，阅读 docs/DEVELOPMENT.md。
检查 Apple 芯片、macOS、Swift 和 SDK、Python 3.11+、Node.js 22.19+ 和 npm。
缺少工具时帮我准备，遇到系统授权再提示我。进入仓库根目录运行下方命令。
PLAUDE_BUNDLE_PI=1 bash Scripts/build-app.sh release
此命令会安装项目依赖并打包 Pi，无需全局安装 Pi。请勿改用 DMG。
成功后运行 python3 Scripts/check-public-tree.py --bundle
再运行 swift Scripts/check-packaged-launch.swift --public --require-bundled-pi
通过后把 dist/Plaude.app 复制到 ~/Applications 并打开，带我完成首次设置。
保留已有应用、配置和草稿，不覆盖、不强退。密钥由我在应用中填写。`;

  $("#source-prompt")?.addEventListener("click", () => copy(sourcePrompt));

  const news = $(".NewsToast-toast");
  if (news) {
    const key = "plaude.cuet.preview.dismissedAt";
    let dismissed = false;
    try { dismissed = Date.now() - Number(localStorage.getItem(key)) < 96 * 3600000; } catch {}
    if (dismissed) news.remove();
    else {
      const dip = () => {
        const rect = news.getBoundingClientRect();
        const target = document.activeElement;
        const focus = target && target !== document.body && !news.contains(target) && target.getBoundingClientRect();
        const card = $(".LoginCard-methods").getBoundingClientRect();
        const overlap = r => r && r.bottom > rect.top && r.top < rect.bottom && r.right > rect.left;
        news.toggleAttribute("data-dipped", overlap(focus) || overlap(card) || mast.classList.contains("open"));
      };
      setTimeout(() => { dip(); news.dataset.state = "live"; }, reduceMotion.matches ? 0 : 900);
      const events = ["focusin", "focusout", "resize", "scroll"];
      events.forEach(type => window.addEventListener(type, dip, { passive: true }));
      const observer = new MutationObserver(dip);
      observer.observe(mast, { attributeFilter: ["class"] });
      $(".NewsToast-close").onclick = () => {
        try { localStorage.setItem(key, String(Date.now())); } catch {}
        events.forEach(type => window.removeEventListener(type, dip));
        observer.disconnect();
        news.dataset.state = "leaving";
        setTimeout(() => news.remove(), 400);
      };
    }
  }

  const guide = $("#guide");
  const movie = $("#movie");
  const ambient = $$("video[data-src]");
  const inView = new Set();
  const toggle = $(".ambient-toggle");
  let manualPause = false;
  function syncPreviews() {
    for (const video of ambient) {
      const enabled = !reduceMotion.matches && !navigator.connection?.saveData;
      if (toggle) toggle.hidden = !enabled;
      if (enabled && !manualPause && inView.has(video) && !document.hidden && !$("dialog[open]")) {
        if (!video.src) video.src = video.dataset.src;
        video.muted = true;
        video.play().catch(() => {});
      } else video.pause();
    }
  }
  if (ambient.length) {
    let observer;
    function updateVisibility(entries) {
      for (const entry of entries) {
        if (entry.intersectionRatio >= 0.001) inView.add(entry.target);
        else inView.delete(entry.target);
      }
      syncPreviews();
    }
    // A video covered by the fixed header is no longer visible.
    new ResizeObserver(() => {
      observer?.disconnect();
      observer = new IntersectionObserver(updateVisibility, {
        rootMargin: `-${mast.offsetHeight}px 0px 0px`, threshold: 0.001,
      });
      for (const video of ambient) observer.observe(video);
    }).observe(mast);
    for (const video of ambient) {
      video.onplaying = () => video.toggleAttribute("data-on", true);
    }
    reduceMotion.addEventListener("change", syncPreviews);
    document.addEventListener("visibilitychange", syncPreviews);
    if (toggle) toggle.onclick = () => {
      manualPause = !manualPause;
      toggle.setAttribute("aria-label", manualPause ? "播放背景视频" : "暂停背景视频");
      toggle.toggleAttribute("data-paused", manualPause);
      syncPreviews();
    };
  }

  for (const dialog of [guide, movie].filter(Boolean)) {
    $(".close", dialog).onclick = () => dialog.close();
    dialog.onclick = e => {
      const rect = dialog.getBoundingClientRect();
      if (e.target === dialog && (e.clientX < rect.left || e.clientX > rect.right ||
          e.clientY < rect.top || e.clientY > rect.bottom)) dialog.close();
    };
    dialog.onclose = () => {
      const player = $("video", dialog);
      if (player) {
        player.pause();
        player.removeAttribute("src");
        player.load();
      }
      dialog.invoker?.focus({ preventScroll: true });
      syncPreviews();
    };
  }
  for (const button of $$("[data-video]")) {
    button.onclick = () => {
      const player = $("video", movie);
      player.poster = $("img", button).src;
      player.src = "assets/plaude-" + button.dataset.video + ".mp4";
      movie.invoker = button;
      movie.showModal();
      syncPreviews();
      player.play().catch(() => {});
    };
  }

  for (const wrapper of $$(".Video-video")) {
    const video = $("video", wrapper);
    const cover = $(".Video-thumbnailOverlay", wrapper);
    video.controls = false;
    cover.onclick = () => {
      cover.hidden = true;
      video.controls = true;
      video.focus({ preventScroll: true });
      video.play().catch(() => notify("视频未能自动播放，请使用播放器重试"));
    };
    video.onended = () => { video.controls = false; cover.hidden = false; video.load(); };
    document.addEventListener("visibilitychange", () => { if (document.hidden) video.pause(); });
  }

  // Skill grid shared with rendered Mac library
  if ($(".skill-grid")) {
    for (const [i, skill] of PiSkills.entries()) {
      const tile = document.createElement("button");
      tile.innerHTML = `${skill.icon}<span>${skill.name}<small>${skill.id}</small></span>`;
      tile.setAttribute("aria-haspopup", "dialog");
      tile.style.setProperty("--order", i % 3);
      tile.onclick = () => {
        $("#guide-title").textContent = skill.name;
        const body = $(".guide-body", guide);
        body.innerHTML = `<p>${skill.info}</p><h3>试试这样问</h3><p>“${skill.prompt}”</p><button class="btn secondary">复制示例</button>`;
        $("button", body).onclick = () => copy(skill.prompt);
        guide.invoker = tile;
        guide.showModal();
        syncPreviews();
        guide.scrollTop = 0;
      };
      $(".skill-grid").append(tile);
      reveals.observe(tile);
    }
  }

  // Smooth height-animated FAQ accordion
  const faqs = $$(".faq details");
  const transitions = new WeakMap();
  function expand(item, open) {
    const from = item.getBoundingClientRect().height;
    transitions.get(item)?.cancel();
    item.open = open;
    const to = item.getBoundingClientRect().height;
    if (reduceMotion.matches || from === to) return;
    item.open = true;
    const animation = item.animate([{ height: from + "px" }, { height: to + "px" }], {
      duration: 360,
      easing: "cubic-bezier(.25,1,.5,1)",
    });
    transitions.set(item, animation);
    animation.onfinish = () => {
      item.open = open;
      transitions.delete(item);
    };
  }
  function selectFaq(item) {
    const open = !item.classList.contains("selected");
    for (const other of faqs) {
      const selected = other === item && open;
      if (other.classList.contains("selected") === selected) continue;
      other.classList.toggle("selected", selected);
      expand(other, selected);
    }
  }
  for (const item of faqs) {
    item.classList.toggle("selected", item.open);
    $("summary", item).onclick = (e) => {
      e.preventDefault();
      selectFaq(item);
    };
  }
  if (faqs.length && $("main").dataset.page === "resources") {
    function search(term) {
      const q = term.toLowerCase();
      const match = q && (faqs.find(item => $("summary", item).textContent.toLowerCase().includes(q))
        || faqs.find(item => item.textContent.toLowerCase().includes(q)));
      if (!match) return notify("未找到相关问题，试试“Cuet”、“权限”或“模型”");
      if (!match.classList.contains("selected")) selectFaq(match);
      $("summary", match).focus({ preventScroll: true });
      match.scrollIntoView({ block: "center", behavior: scrollMode() });
    }
    $("footer form").onsubmit = e => {
      e.preventDefault();
      search($("input", e.target).value.trim());
    };
    const term = new URLSearchParams(location.search).get("q");
    if (term) window.addEventListener("load", () => search(term.trim()));
  }

  if ($("#cuet-orb")) CuetDemo.mount();
})();
