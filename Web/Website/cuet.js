// Interactive Cuet floating orb & voice sheet powered by local audio samples and 40 Hz waveforms.
const CuetDemo = (() => {
  const icons = {
    sound: 'M3 8h4l5-4v16l-5-4H3z M16 8q4 4 0 8 M19 5q7 7 0 14',
    silent: 'M3 8h4l5-4v16l-5-4H3z M16 9l6 6m0-6-6 6',
    replay: 'M4 11a8 8 0 1 1 2 7 M4 5v6h6',
    close: 'M6 6l12 12M18 6 6 18',
  };
  const photos = { pasture: "07", rail: "27", tug: "21" };
  const labels = {
    meeting: "评审改到几点了？",
    prepare: "需要带什么？",
    remind: "十分钟后提醒我",
    handoff: "交给 Duet 处理",
    translate: "翻译这段英文",
    rewrite: "把回信写短一点",
    pasture: "牧人在看什么",
    rail: "铁轨怎样引导视线",
    tug: "给船配一句旁白",
  };
  const icon = key => '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + icons[key] + '"/></svg>';
  const button = (key, text) => '<button data-op="' + key + '">' + text + '</button>';
  const clamp = (value, min, max) => Math.max(min, Math.min(max, value));
  const motion = matchMedia("(prefers-reduced-motion: reduce)");

  function placement(layer, orb, sheet) {
    let anchor, drag, moved, flight, above = false;
    const bounds = () => {
      const screen = window.visualViewport;
      const { width, height, offsetTop: top } = screen || { width: innerWidth, height: innerHeight, offsetTop: 0 };
      const mast = document.querySelector(".mast");
      const inset = height < 540 ? top : Math.max(top, mast ? mast.offsetHeight : 0);
      return { width, height: height + top - inset, inset };
    };
    function place() {
      if (layer.hidden) return;
      const { width, height, inset } = bounds();
      const x = clamp(anchor ? width * anchor.x : width - 54, 43, width - 43);
      const y = inset + clamp(anchor ? height * anchor.y : 56, 43, height - 43);
      const side = Math.max(x, width - x) >= sheet.offsetWidth + 64 && Math.abs(x / width - 0.5) > 0.18;
      const below = height + inset - y, over = y - inset;
      if (Math.abs(below - over) > 16) above = over > below;
      const room = side ? height - 24 : Math.max(over, below) - 54;
      sheet.style.maxHeight = Math.max(96, room) + "px";
      const w = sheet.offsetWidth, h = sheet.offsetHeight;
      const left = side ? (x < width / 2 ? x + 48 : x - w - 48) : x - w / 2;
      const target = side ? y - h / 2 : above ? y - h - 42 : y + 42;
      const sx = clamp(left, 12, width - w - 12);
      const sy = clamp(target, inset + 10, inset + height - h - 10);
      sheet.style.left = sx + "px";
      sheet.style.top = sy + "px";
      sheet.style.transformOrigin = (x - sx) + "px " + (y - sy) + "px";
      orb.style.left = x + "px";
      orb.style.top = y + "px";
    }
    function launch(origin) {
      anchor = null;
      place();
      if (motion.matches || !origin.width) return;
      const rect = orb.getBoundingClientRect();
      const dx = origin.left + origin.width / 2 - rect.left - rect.width / 2;
      const dy = origin.top + origin.height / 2 - rect.top - rect.height / 2;
      flight = orb.animate([
        { transform: "translate(" + dx + "px," + dy + "px) scale(" + origin.width / rect.width + ")" },
        { transform: "translate(" + (dx * 0.5 - 28) + "px," + (dy * 0.39) + "px) scale(.94,1.07)", offset: 0.36 },
        { transform: "translate(0,-5px) scale(1.04,.97)", offset: 0.82 },
        { transform: "none" }
      ], { duration: 510, easing: "cubic-bezier(.22,.72,.22,1)" });
    }
    function move(x, y) {
      const { width, height, inset } = bounds();
      anchor = { x: x / width, y: (y - inset) / height };
      place();
    }
    orb.onpointerdown = e => {
      moved = false;
      if (layer.hidden || !e.isPrimary || e.button) return;
      flight?.cancel();
      const rect = orb.getBoundingClientRect();
      drag = { startX: e.clientX, startY: e.clientY, x: rect.left + rect.width / 2, y: rect.top + rect.height / 2 };
      orb.setPointerCapture(e.pointerId);
    };
    orb.addEventListener("pointermove", e => {
      if (!drag || !orb.hasPointerCapture(e.pointerId)) return;
      const dx = e.clientX - drag.startX, dy = e.clientY - drag.startY;
      if (!moved && Math.hypot(dx, dy) <= 6) return;
      moved = true;
      layer.classList.add("moving");
      move(drag.x + dx, drag.y + dy);
    });
    orb.onlostpointercapture = () => { drag = null; layer.classList.remove("moving"); };
    orb.onkeydown = e => {
      if (layer.hidden || !e.key.startsWith("Arrow")) return;
      e.preventDefault();
      const dx = Number(e.key === "ArrowRight") - Number(e.key === "ArrowLeft");
      const dy = Number(e.key === "ArrowDown") - Number(e.key === "ArrowUp");
      move(parseFloat(orb.style.left) + dx * 32, parseFloat(orb.style.top) + dy * 32);
    };
    new ResizeObserver(place).observe(sheet);
    window.addEventListener("resize", place);
    window.visualViewport?.addEventListener("resize", place);
    window.visualViewport?.addEventListener("scroll", place);
    return { place, launch, moved: () => moved, reset() { flight?.cancel(); drag = null; orb.removeAttribute("style"); } };
  }

  function mount() {
    const dock = document.querySelector(".orb-dock");
    const layer = document.querySelector(".cuet-layer");
    const orb = document.querySelector("#cuet-orb");
    if (!dock || !layer || !orb) return;
    const sheet = layer.querySelector(".cuet-sheet");
    const messages = layer.querySelector(".cuet-messages");
    const options = layer.querySelector(".cuet-options");
    const meter = createCuetOrb(orb);
    const layout = placement(layer, orb, sheet);
    const voice = new Audio();
    let key, invoker, cancelPlayback, turn = 0;
    const sound = layer.querySelector('[data-op="sound"]');
    for (const el of layer.querySelectorAll(".cuet-bar button")) el.innerHTML = icon(el.dataset.op);
    sound.setAttribute("aria-pressed", "false");

    meter.set("idle");

    function cancel() {
      turn++;
      cancelPlayback?.();
      cancelPlayback = null;
      meter.level(0);
      voice.pause();
    }

    function play(name, next) {
      const entry = CuetLines[name];
      if (!entry) return next();
      const { levels } = entry;
      let frame, start = performance.now(), fallback = false, live = true;
      function stop() {
        live = false;
        voice.onended = voice.onerror = null;
        cancelAnimationFrame(frame);
        meter.level(0);
      }
      function finishPlay() {
        if (!live) return;
        stop();
        cancelPlayback = null;
        next();
      }
      function animate(now) {
        if (!live) return;
        if (!fallback && now - start > levels.length * 25 + 1250) return finishPlay();
        const i = Math.floor(fallback ? (now - start) / 25 : voice.currentTime * 40);
        if (fallback && i >= levels.length) return finishPlay();
        meter.level((levels[i] || 0) / 100);
        frame = requestAnimationFrame(animate);
      }
      function silent() {
        if (!live || fallback) return;
        fallback = true;
        start = performance.now();
      }
      cancelPlayback = stop;
      voice.src = "assets/voice/" + name + ".mp3";
      voice.onended = finishPlay;
      voice.onerror = silent;
      voice.play().catch(silent);
      frame = requestAnimationFrame(animate);
    }

    function bubble(kind, text) {
      const el = document.createElement("div");
      el.className = "cuet-" + kind;
      el.textContent = text;
      messages.append(el);
      messages.scrollTop = messages.scrollHeight;
      return el;
    }
    function choices(keys) {
      return keys.map(k => button(k, labels[k])).join("");
    }
    function ready() {
      meter.set("idle");
      const next = photos[key]
        ? Object.keys(photos).filter(k => k !== key)
        : key === "translate"
          ? ["rewrite", "meeting"]
          : ["prepare", "remind", "handoff"].filter(k => k !== key);
      options.innerHTML = choices(next);
      layout.place();
    }
    function finish() {
      if (key === "handoff") {
        bubble("result", "").innerHTML = '<small>✓　Duet 频道任务 · 已完成</small><strong>周五设计评审提纲</strong>'
          + button("task", "查看提纲");
      }
      if (key === "remind") {
        bubble("result", "").innerHTML = '<small>Cuet 提醒</small><strong>10 分钟后　发评审材料</strong>'
          + button("cancel-reminder", "取消提醒");
      }
      ready();
      messages.scrollTop = messages.scrollHeight;
      if (key === "handoff" || key === "remind") {
        meter.set("done");
        const timer = setTimeout(() => meter.set("idle"), DuetFrames.done.length * 83);
        cancelPlayback = () => clearTimeout(timer);
      }
    }
    function ask(name) {
      if (!CuetLines[name + "0"]) name = "meeting";
      cancel();
      const id = turn;
      key = name;
      messages.replaceChildren();
      if (photos[name]) {
        const image = new Image();
        image.src = "assets/examples/" + photos[name] + ".webp";
        image.alt = descriptions[name];
        messages.append(image);
      }
      if (name === "translate") bubble("quote", "Friday’s design review has moved to 3 pm.");
      if (name === "rewrite") bubble("quote", "关于周五下午三点的这场评审，我会到场参加，并携带新版首页供大家讨论。");
      bubble("you", CuetLines[name + "0"].text);
      options.innerHTML = button("interrupt", "打断") + choices(key === "meeting" ? ["prepare", "remind"] : ["meeting", "handoff"].filter(k => k !== key));
      function reply() {
        meter.set("work");
        const timer = setTimeout(() => {
          if (turn !== id) return;
          meter.set("speaking");
          bubble("reply", CuetLines[name + "1"].text);
          play(name + "1", finish);
        }, motion.matches ? 0 : 780);
        cancelPlayback = () => clearTimeout(timer);
      }
      meter.set("listening");
      play(name + "0", reply);
      layout.place();
    }
    function open(from) {
      invoker = from;
      if (layer.hidden) {
        const rect = orb.getBoundingClientRect();
        const origin = rect.top < innerHeight && rect.bottom > 0 ? rect : from.getBoundingClientRect();
        layer.hidden = false;
        layer.append(orb);
        layout.launch(origin);
      }
      ask(from.dataset.cuet || "meeting");
      orb.setAttribute("aria-label", "打断或拖动 Cuet");
      orb.focus({ preventScroll: true });
    }
    function close() {
      cancel();
      messages.replaceChildren();
      meter.set("idle");
      layout.reset();
      dock.append(orb);
      layer.hidden = true;
      orb.setAttribute("aria-label", "唤起 Cuet");
      if (invoker?.getClientRects().length) invoker.focus({ preventScroll: true });
    }

    for (const el of document.querySelectorAll("[data-cuet]")) el.onclick = () => open(el);
    orb.onclick = e => {
      if (e.detail && layout.moved()) return;
      if (layer.hidden) return open(orb);
      if (options.querySelector('[data-op="interrupt"]')) { cancel(); ready(); }
      else ask(key);
    };
    layer.onclick = e => {
      const control = e.target.closest("[data-op]");
      if (!control) return;
      const op = control.dataset.op;
      if (op === "close") return close();
      if (op === "sound") {
        voice.muted = !voice.muted;
        sound.innerHTML = icon(voice.muted ? "silent" : "sound");
        sound.setAttribute("aria-label", voice.muted ? "开启声音" : "静音");
        sound.setAttribute("aria-pressed", String(voice.muted));
      }
      if (op === "interrupt") { cancel(); ready(); }
      if (op === "replay") ask(key);
      if (op === "cancel-reminder") control.parentElement.textContent = "已取消提醒";
      if (op === "task") {
        const expanded = control.getAttribute("aria-expanded") === "true";
        control.setAttribute("aria-expanded", String(!expanded));
        control.textContent = expanded ? "查看提纲" : "收起提纲";
        if (expanded) control.previousElementSibling.remove();
        else control.insertAdjacentHTML("beforebegin", "<ol><li>对照两份用户反馈</li><li>演示新版首页</li><li>确认修改项与负责人</li></ol>");
        messages.scrollTop = messages.scrollHeight;
      }
      if (Object.hasOwn(labels, op)) ask(op);
    };
    document.addEventListener("keydown", e => {
      if (!layer.hidden && e.key === "Escape") close();
    });
    document.addEventListener("visibilitychange", () => {
      if (!layer.hidden && document.hidden) { cancel(); ready(); }
    });
    const tabs = [...document.querySelectorAll('[role="tab"]')];
    const strip = tabs[0].parentElement;
    const still = document.querySelector(".footage");
    const query = still.querySelector("button");
    const descriptions = { pasture:"马背上的牧人望向牛群", rail:"木制雪棚里伸向远处的铁轨", tug:"纽约港天际线前的一艘拖船" };
    still.querySelector("span").onclick = () => query.click();
    for (const option of document.querySelectorAll("[data-shot]")) {
      option.onclick = () => {
        if (!layer.hidden) close();
        const shot = option.dataset.shot;
        for (const item of option.parentElement.children) item.setAttribute("aria-pressed", String(item === option));
        still.dataset.current = shot;
        const image = still.querySelector("img");
        image.src = "assets/examples/" + photos[shot] + ".webp";
        image.alt = descriptions[shot];
        query.dataset.cuet = orb.dataset.cuet = shot;
        query.textContent = CuetLines[shot + "0"].text;
      };
    }
    function measure() {
      const tab = strip.querySelector('[aria-selected="true"]');
      strip.style.setProperty("--indicator-w", tab.offsetWidth + "px");
      strip.style.setProperty("--indicator-x", tab.offsetLeft + "px");
    }
    function select(tab) {
      if (!layer.hidden) close();
      for (const button of tabs) {
        const selected = tab === button;
        button.setAttribute("aria-selected", String(selected));
        button.tabIndex = selected ? 0 : -1;
        const panel = document.getElementById(button.getAttribute("aria-controls"));
        panel.hidden = !selected;
        if (selected) orb.dataset.cuet = panel.querySelector("[data-cuet]").dataset.cuet;
      }
      measure();
    }
    for (const [i, tab] of tabs.entries()) {
      tab.onclick = () => select(tab);
      tab.onkeydown = e => {
        const target = { ArrowRight:i+1, ArrowLeft:i-1, Home:0, End:tabs.length-1 }[e.key];
        if (target === undefined) return;
        e.preventDefault();
        const next = tabs[(tabs.length + target) % tabs.length];
        select(next);
        next.focus();
      };
    }
    function followHash() {
      const match = tabs.find(b => "#" + b.getAttribute("aria-controls") === location.hash);
      if (!match) return;
      select(match);
      document.querySelector("#cuet-scenes").scrollIntoView();
    }
    select(tabs[0]);
    new ResizeObserver(measure).observe(strip);
    window.addEventListener("hashchange", followHash);
    window.addEventListener("load", followHash);
  }
  return { mount };
})();
