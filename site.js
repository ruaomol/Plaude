"use strict";
(() => {
  const $ = (selector, root = document) => root.querySelector(selector);
  const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
  const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
  const desktop = matchMedia("(min-width:981px)");
  const scrollMode = () => (reduceMotion.matches ? "instant" : "smooth");

  const timeline = $("#day");
  PlaudeTour.start();
  Presentation.mountLine({ color: "#faf9f5", play: true });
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
  for (const button of $$("[data-scene]")) {
    button.onclick = () => {
      closeNav();
      PlaudeTour.jump(Number(button.dataset.scene));
    };
  }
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
  $$("[data-copy]").forEach(
    (el) => (el.onclick = () => copy($("p", el.parentElement).textContent.slice(1, -1))),
  );
  $("#copy-page").onclick = () =>
    copy(
      [
        "# Plaude",
        $(".HeroIllustration__subheadline").textContent,
        ...PlaudeTour.day.map((s) => `## ${s.label} · ${s.title}\n\n${s.body}`),
        ...$$(".rules article, .features article, .faq details").map(
          (el) => `## ${$("h3, summary", el).textContent}\n\n${$("p", el).textContent}`,
        ),
      ].join("\n\n"),
    );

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

  const guides = {
    mac: [
      "在 Mac 上安装 Plaude",
      `<p>适用于 Apple 芯片 Mac，系统需要 macOS 14 或更新版本。安装包尚未经过 Apple 公证。</p>
      <div class="buttonGroup">
        <a class="btn" href="https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg">在 Mac 上安装</a>
        <a class="btn secondary" href="https://github.com/ruaomol/Plaude" target="_blank" rel="noopener noreferrer">查看 GitHub</a>
      </div>
      <p><a class="text-action" href="https://github.com/ruaomol/Plaude/releases/latest" target="_blank" rel="noopener noreferrer">版本与校验文件</a></p>
      <h3>安装应用</h3><p>打开 Plaude.dmg，把 Plaude 拖进「应用程序」。更新前，先保存工作并退出旧版。</p>
      <h3>开始聊天</h3><p>点「使用随附 Pi」→「连接聊天模型」→「添加模型」。填入你的模型信息，点「保存并连接」。通话可稍后设置。</p>
      <h3>想从源码安装？</h3><p>复制指令，发给能在 Mac 上执行命令的 AI 助手。它会下载源码并构建带 Pi 的应用。</p>
      <button class="btn secondary" data-source-prompt>复制 AI 源码安装指令</button>`,
    ],
    setup: [
      "第一次打开 Plaude",
      `<h3>配置模型</h3><p>点「使用随附 Pi」→「连接聊天模型」→「添加模型」。按提供商要求填写接口地址、模型 ID 和密钥，点「保存并连接」，再选择聊天模型。</p>
      <h3>从对话切到 Code</h3><p>点击侧栏顶部的代码图标，选择一个本机文件夹。可以先用规划模式了解项目，再决定是否修改文件。</p>
      <h3>找同事一起做</h3><p>点击侧栏顶部的 Bot 图标，使用「协作」交代工作。也可以选择一位同事，单独讨论。</p>`,
    ],
    skills: [
      "使用 Pi 技能",
      `<p>在 Plaude 侧栏点「自定义」，打开 Skills。「我的」列出随应用提供和你已安装的技能。点开一项可以查看说明。</p>
       <h3>在新对话中试用</h3><p>选「试用」，Plaude 会把示例放到新对话的输入框里。补上材料和要求，确认后再发送。</p>
       <h3>添加更多技能</h3><p>到「发现」里搜索 Pi 技能，查看来源和内容，确认添加后再使用。</p>`,
    ],
  };
  const guide = $("#guide");
  guide.addEventListener("click", (event) => {
    if (event.target.closest("[data-source-prompt]")) copy(sourcePrompt);
  });
  const movie = $("#movie");
  const player = $("video", movie);
  // Match the preview tile's visibility threshold and delay. The full player
  // is only loaded on demand and has its own playhead.
  const preview = $(".hero-video-loop");
  let inView = false;
  function syncPreview() {
    if (!inView || document.hidden || reduceMotion.matches || guide.open || movie.open) {
      preview.removeAttribute("data-on");
      preview.pause();
      return;
    }
    if (!preview.hasAttribute("src")) preview.src = "assets/preview.mp4";
    preview.muted = true;
    preview.play().catch(() => preview.removeAttribute("data-on"));
  }
  preview.addEventListener("timeupdate", () => {
    preview.toggleAttribute(
      "data-on",
      !preview.paused && preview.currentTime >= 3.5 && preview.currentTime < preview.duration - 0.6,
    );
  });
  // The sticky mast hides the upper strip of the viewport.
  let previewObserver;
  function watchPreview() {
    previewObserver?.disconnect();
    const top = Math.ceil(mast.getBoundingClientRect().height);
    previewObserver = new IntersectionObserver(
      (entries) => {
        inView = entries[entries.length - 1].intersectionRatio >= 0.25;
        syncPreview();
      },
      { rootMargin: `-${top}px 0px 0px 0px`, threshold: [0, 0.25] },
    );
    previewObserver.observe(preview.parentElement);
  }
  new ResizeObserver(watchPreview).observe(mast);
  document.addEventListener("visibilitychange", syncPreview);
  reduceMotion.addEventListener("change", syncPreview);
  for (const dialog of [guide, movie]) {
    $(".close", dialog).onclick = () => dialog.close();
    dialog.addEventListener("click", (e) => {
      const r = dialog.getBoundingClientRect();
      if (
        e.target === dialog &&
        (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom)
      )
        dialog.close();
    });
    dialog.addEventListener("close", () => {
      syncPreview();
      if (dialog === movie) {
        player.pause();
        player.removeAttribute("src");
        player.load();
      }
      if (
        dialog.invoker?.getClientRects().length &&
        getComputedStyle(dialog.invoker).visibility === "visible"
      )
        dialog.invoker.focus({ preventScroll: true });
    });
  }
  $$("[data-guide]").forEach(
    (el) =>
      (el.onclick = () => {
        const [title, content] = guides[el.dataset.guide];
        $("#guide-title").textContent = title;
        const body = $(".guide-body", guide);
        body.innerHTML = content;
        guide.invoker = el;
        guide.showModal();
        syncPreview();
        guide.scrollTop = 0;
      }),
  );
  $$("[data-video]").forEach(
    (el) =>
      (el.onclick = () => {
        movie.invoker = el;
        movie.showModal();
        syncPreview();
        player.src = "assets/plaude-mac.mp4";
        player.play().catch(() => {}); // Native controls remain available if autoplay is disabled.
      }),
  );

  // The artwork and skill names are shared with the rendered Mac library.
  for (const [i, skill] of PiSkills.entries()) {
    const tile=document.createElement('button');
    tile.innerHTML=`${skill.icon}<span>${skill.name}<small>${skill.id}</small></span>`;
    tile.setAttribute("aria-haspopup","dialog");
    tile.style.setProperty("--order",i%3);
    tile.onclick=()=>{
      $('#guide-title').textContent=skill.name;
      const body=$('.guide-body',guide);
      body.innerHTML=`<p>${skill.info}</p><h3>试试这样说</h3><p>“${skill.prompt}”</p><button class="btn secondary">复制示例</button>`;
      $('button',body).onclick=()=>copy(skill.prompt);
      guide.invoker=tile;
      guide.showModal();syncPreview();
      guide.scrollTop=0;
    };
    $('.skill-grid').append(tile);
    reveals.observe(tile);
  }

  // Animate height in both directions, even if the user changes their mind mid-flight.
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
  $("footer form").onsubmit = (e) => {
    e.preventDefault();
    const term = $("input", e.target).value.trim().toLowerCase();
    const match = term && faqs.find((item) => item.textContent.toLowerCase().includes(term));
    if (!match) return notify("没有找到相关问题，试试“界面”或“模型”");
    if (!match.classList.contains("selected")) selectFaq(match);
    $("summary", match).focus({ preventScroll: true });
    match.scrollIntoView({ block: "center", behavior: scrollMode() });
  };
  const news = $(".news");
  let dismissed = false;
  function showNews() {
    if (!dismissed && desktop.matches && timeline.getBoundingClientRect().bottom < innerHeight * 0.5) {
      news.hidden = false;
      window.removeEventListener("scroll", showNews);
    }
  }
  news.onclick = (e) => {
    if (e.target.closest("button,a")) {
      dismissed = true;
      news.hidden = true;
    }
  };
  window.addEventListener("scroll", showNews, { passive: true });
})();
