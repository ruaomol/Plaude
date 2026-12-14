// Shared chrome. Only inner pages have a breadcrumb and page index.
(() => {
  const main = document.querySelector("main");
  const page = main.dataset.page;
  const repo = "https://github.com/ruaomol/Plaude";
  const brand = '<a href="index.html" class="brand" aria-label="Plaude 首页"><img src="assets/spark.svg" alt="">Plaude</a>';
  const products = [
    ["Plaude 桌面版", "work.html"], ["Plaude Code", "work.html#code"],
    ["Plaude Bot", "work.html#bot"], ["Plaude Duet", "duet.html"],
  ];
  const features = [
    ["Cuet", "cuet.html"], ["技能", "skills.html"], ["权限", "work.html#safety"],
  ];
  const resources = [
    ["帮助中心", "resources.html"], ["使用指南", repo + "/blob/main/docs/USER_GUIDE.md"],
    ["版本更新", repo + "/releases"], ["反馈问题", repo + "/issues/new/choose"],
  ];
  const links = (list) => list.map(([name, url]) => `<a href="${url}">${name}</a>`).join("");
  const menu = (name, id, list) => `<div class="group">
    <button aria-expanded="false" aria-controls="${id}">${name}</button>
    <div class="popover" id="${id}"><div>${links(list)}</div></div>
  </div>`;
  const topics = [...main.querySelectorAll("[data-topic]")].map(el => [el.dataset.topic, "#" + el.id]);
  const parent = main.dataset.section;
  const sub = `<div class="sub"><div class="container trail">
    <span id="crumbs">${parent ? `<a href="${parent === "产品" ? "work.html" : "index.html"}">${parent}</a>/` : ""}<span>${main.dataset.name}</span></span>
    <div class="group explore">
      <button aria-expanded="false" aria-controls="contents">探索本页</button>
      <div class="popover" id="contents"><div>${links(topics)}<button id="copy-page">复制本页为 Markdown</button></div></div>
    </div>
  </div></div>`;

  document.body.insertAdjacentHTML("afterbegin", `<a class="skip" href="#main">跳到正文</a>
    <header class="mast">
      <div class="container primary">${brand}
        <button class="hamburger" aria-expanded="false" aria-controls="navigation" aria-label="打开导航"><i></i></button>
        <nav id="navigation" aria-label="网站导航">
          ${menu("产品", "products", products)}
          ${menu("功能", "capabilities-nav", features)}
          <a href="design.html">短片</a>
          ${menu("资源", "resources-nav", resources)}
          <a href="download.html">下载</a>
          <a class="btn secondary outline" href="${repo}">GitHub</a>
          <a class="btn" href="${repo}/releases/download/v0.2.1/Plaude.dmg">下载 Mac 版</a>
        </nav>
      </div>
      ${page === "home" ? "" : sub}
    </header>`);

  if (!main.hasAttribute("data-single")) document.body.insertAdjacentHTML("beforeend", `<footer class="dark">
    <div class="container footer-grid">
      <div>${brand}
        <form role="search" action="resources.html"><input name="q" aria-label="搜索常见问题" placeholder="搜索常见问题…" type="search" required><button aria-label="搜索">↑</button></form>
        <p class="copyright">© 2026 Plaude<br>独立项目，与 Anthropic 无隶属关系。</p>
      </div>
      <div><h3>产品</h3>${links(products)}</div>
      <div><h3>功能</h3>${links(features)}</div>
      <div><h3>开始使用</h3>${links([["下载 Mac 版", repo + "/releases/download/v0.2.1/Plaude.dmg"], ["连接模型", "download.html#setup"], ["GitHub", repo], ["Plaude 短片", "design.html"]])}</div>
      <div><h3>资源</h3>${links(resources)}${page === "design" ? '<a href="assets/credits.txt">音频署名</a><a href="assets/horizon-lettering.txt">字形工具许可</a>' : ""}</div>
    </div>
  </footer>`);
  document.body.insertAdjacentHTML("beforeend", `<div role="status" id="notice"></div>`);

  if (page === "home") document.body.insertAdjacentHTML("beforeend", `
    <aside class="NewsToast-toast" data-state="armed" aria-labelledby="announcement">
      <div class="NewsToast-head">
        <span class="NewsToast-kicker"><svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="8" r="7" fill="none" stroke="currentColor"/><path d="M8 7v4m0-6v.5" stroke="currentColor" stroke-width="1.25" stroke-linecap="round"/></svg>新功能</span>
        <button class="NewsToast-close close" aria-label="关闭新功能提示"></button>
      </div>
      <div class="NewsToast-layout">
        <div class="NewsToast-content">
          <h2 id="announcement" class="NewsToast-title">认识 Cuet</h2>
          <p class="NewsToast-body">选中文字或圈出画面，直接问 Cuet。</p>
          <a class="NewsToast-cta btn" href="cuet.html">了解更多</a>
        </div>
        <div class="NewsToast-visual"><img width="76" height="76" src="assets/cuet.svg" alt=""></div>
      </div>
    </aside>`);
})();
