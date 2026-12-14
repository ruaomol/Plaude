// Build the GitHub cover from Plaude's actual demo windows.
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright";
import { fileURLToPath } from "node:url";

const root = new URL("../../Web/Website/", import.meta.url);
const en = process.argv.includes("--en");
const suffix = en ? "-en" : "";
const english = JSON.parse(readFileSync(new URL("readme.en.json", import.meta.url), "utf8"));
const media = fileURLToPath(new URL("../../docs/media/", import.meta.url));
const browser = await chromium.launch({ args: ["--mute-audio"] });
try {
  const page = await browser.newPage({
    viewport: { width: 1280, height: 810 }, deviceScaleFactor: 1.5, reducedMotion: "reduce"
  });
  page.setDefaultTimeout(6000);
  async function open(file) {
    await page.goto(new URL(file, root).href);
    await page.evaluate(() => document.fonts.ready);
  }
  async function capture(name, selector) {
    const target = page.locator(selector);
    if (name.startsWith("buttons/")) {
      await target.screenshot({path:join(media, name+".png"), animations:"disabled", omitBackground:true});
    } else {
      await render(target, join(media, name + suffix + ".png"));
    }
  }

  await open("work.html");
  await page.evaluate(() => {
    const hero = document.createElement("div");
    hero.id = "repo-cover";
    hero.innerHTML = '<div class="cover-copy"><div class="cover-logo"><img src="assets/mac/official-spark.svg" alt="">Plaude</div><div class="cover-modes">Chat · Code · Bot · Cuet · Duet</div></div><div id="cover-preview"></div>';
    document.body.prepend(hero);
    const demo = MacDemo.mount(hero.querySelector("#cover-preview"), 1);
    demo.show(1, "manual");
  });
  await page.addStyleTag({ content:`
    body,html {background:transparent!important}
    #repo-cover {position:relative;z-index:9999;isolation:isolate;width:1280px;height:524px;
      display:grid;grid-template-columns:48% 52%;align-items:center;border-radius:30px;overflow:hidden;
      background:#e6e2d8 url(assets/textures/loop.svg) center/cover no-repeat}
    .cover-copy {text-align:center; padding-left:24px}
    .cover-logo {font:500 115px/1 var(--font-anthropic-serif);letter-spacing:-6px;
      display:flex;align-items:center;justify-content:center;gap:19px;color:#24231f}
    .cover-logo img {width:97px;height:97px}
    .cover-modes {font:450 24px/1.4 var(--font-anthropic-sans);margin-top:18px;color:#56534c;letter-spacing:.3px}
    #cover-preview {width:665px;transform:translate(-15px,1px)}
    #cover-preview .transport,#cover-preview .wallpaper {display:none}
    #cover-preview .mac {box-shadow:0 25px 52px -21px #3936255c,0 1px 3px #14141318}
  `});
  await page.evaluate(() => { window.scrollTo(0,0); return document.fonts.ready; });
  await page.locator('#cover-preview [data-action="test"]').click();
  await page.locator("#cover-preview .diff").getByText("测试通过", {exact:false}).waitFor();

  const cover = page.locator("#repo-cover");
  const mac = cover.locator(".mac");
  if (en) await capture("overview", "#repo-cover");
  await record(cover, "desktop", async (frame, press) => {
    await frame(2300);
    await press(mac.locator('[data-action="case:0"]'));
    const slider = mac.getByRole("slider");
    for (const value of [150, 160, 180, 210, 230, 250, 260]) {
      await slider.fill(String(value));
      await frame(value === 150 ? 850 : value === 260 ? 1300 : 70);
    }
    await press(mac.locator('[data-action="case:2"]'));
    await frame(1700);
    await press(mac.locator('[data-action="report:0"]'));
    await frame(1500);
    await press(mac.locator('[data-action="mode:1"]'));
    await mac.locator('[data-action="case:1"]').click();
    await frame(1200);
    await press(mac.locator('[data-action="test"]'));
    await frame(450);
  });

  if (!en) await buttons(page, capture);
  await open("cuet.html");
  await page.locator("#tab-frame").click();
  const symbol = readFileSync(new URL("assets/cuet.svg", root), "utf8");
  const art = new URL("../../docs/media/art/poet.webp", import.meta.url).href;
  await page.evaluate(({symbol, art}) => {
    const scene = document.querySelector("#frame .footage");
    scene.removeAttribute("data-current");
    scene.querySelector("img").src = art;
    scene.querySelector("button").textContent = "这是什么传统艺术？";
    scene.querySelector("button").insertAdjacentHTML("afterbegin", '<img width="24" height="24" src="assets/cuet.svg" alt="">');
    scene.id = "repo-sample";
    document.body.prepend(scene);
    const logo = new DOMParser().parseFromString(symbol, "image/svg+xml").documentElement;
    logo.querySelector("rect").remove();
    logo.id = "repo-logo";
    document.body.prepend(logo);
  }, {symbol, art});
  await panel(page, "Cuet", "划词 · 圈选 · 追问", "#dedde9", "topo");
  await page.addStyleTag({content:`
    #repo-sample.footage {width:614px;max-width:none}
    #repo-sample.footage button {font-size:18px}
    #repo-sample.footage button img {border-radius:7px}
    #repo-sample.footage span {left:4%;top:39%;border-radius:10px}
  `});
  const select = (w, h, opacity) => page.locator("#repo-sample").evaluate((el, [w,h,opacity]) => {
    Object.assign(el.querySelector("span").style,
      {width:w+"%",height:h+"%",opacity: w ? "1":"0"});
    el.querySelector("button").style.opacity=opacity;
  }, [w,h,opacity]);
  await select(17, 52, 1);
  await capture("cuet-still", "#repo-panel");
  await record(page.locator("#repo-panel"), "cuet", async frame => {
    await frame(2650);
    await select(0, 0, 0);
    await frame(1050);
    for (let i=1; i<=14; i++) {
      const t = 1 - (1 - i / 14) ** 2;
      await select(17*t, 52*t, 0);
      await frame(55);
    }
    for (let i=1; i<=6; i++) {
      await select(17,52,i/6);
      await frame(52);
    }
  });

  await open("duet.html");
  await page.locator("#try-duet").click();
  const stage = page.locator("#duet-stage");
  await stage.locator(".duet-mark-pill svg path[d]").first().waitFor({state:"attached"});
  await page.evaluate(() => {
    const logo = document.querySelector("#duet-stage .duet-mark-pill svg").cloneNode(true);
    logo.id = "repo-logo";
    document.body.prepend(logo);
    const container = document.createElement("div");
    container.id = "repo-sample";
    document.body.prepend(container);
    container.append(document.getElementById("duet-stage"));
  });
  await panel(page, "Duet", "频道 · 任务 · 文档", "#d8e5e9", "swoop");
  await page.addStyleTag({content:`
    #repo-sample:has(#duet-stage) {width:614px;height:426px;position:relative}
    #repo-sample #duet-stage {width:800px;position:absolute;top:0;left:0;transform:scale(.7675);transform-origin:top left}
    #repo-sample #duet-stage .duet-window {height:555px}
    #repo-panel .duet-thread {scroll-behavior:auto!important}
  `});
  await capture("duet-still", "#repo-panel");
  await record(page.locator("#repo-panel"), "duet", async (frame, press) => {
    await frame(1650);
    await press(stage.getByRole("button", {name:"预览 整理大阪首日行程"}));
    await stage.getByRole("button", {name:"在频道中打开"}).waitFor();
    await frame(2300);
    await press(stage.getByRole("button", {name:"在频道中打开"}));
    await frame(1450);
    await press(stage.getByRole("tab", {name:"制作"}));
    await frame(1350);
    await press(stage.getByText("京都交通.md"));
    await stage.getByRole("region").getByText(/四条站/).first().waitFor();
    await frame(2350);
  });
} finally {
  await browser.close();
}

// Translate only the frame being captured. Restore each node before the
// next interaction so the demo and its event handlers keep their own state.
async function render(target, path) {
  if (en) await target.evaluate((el, copy) => {
    const walk = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    const restore = [];
    for (let n; (n = walk.nextNode());) {
      const label = n.data.trim();
      if (!/\p{Script=Han}/u.test(label)) continue;
      const amount = label.match(/^(\d+) 元$/);
      const value = amount ? "¥" + amount[1] : copy[label];
      if (!value) throw new Error("Missing label: " + label);
      restore.push([n,n.data]);
      n.data = n.data.replace(label,value);
    }
    el.restoreLabels = () => { for (const [n,v] of restore) n.data = v; };
  }, english);
  try {
    await target.screenshot({path, animations:"disabled", omitBackground:true});
  } finally {
    if (en) await target.evaluate(el => el.restoreLabels());
  }
}

async function record(target, name, sequence) {
  const tmp = mkdtempSync(join(tmpdir(), "plaude-demo-"));
  const args = ["-loop","0","-kmax","0","-lossless","-m","3"];
  try {
    const frame = async ms => {
      const image = join(tmp, args.length + ".png");
      await target.page().mouse.move(0,0);
      await render(target, image);
      args.push("-d", String(ms), image);
    };
    const press = async button => {
      const id = "repo-pointer";
      const destination = await button.boundingBox();
      const box = await target.boundingBox();
      const x = destination.x - box.x + destination.width * .58;
      const y = destination.y - box.y + destination.height * .55;
      await target.evaluate((el,id) => {
        const pointer = document.createElement("div");
        pointer.id = id;
        pointer.style.cssText = "position:absolute;z-index:999;pointer-events:none;transform-origin:3px 3px;filter:drop-shadow(0 1px 2px #14141355)";
        pointer.innerHTML = '<svg width="22" height="26" viewBox="0 0 22 26"><path d="M2 2v20l5-5 3.6 7.7 4.2-2-3.7-7.6H19Z" fill="#171714" stroke="white" stroke-linejoin="round" stroke-width="1.6"/></svg>';
        el.append(pointer);
      },id);
      const pointer = target.locator("#" + id);
      for (let i=0; i<=9; i++) {
        const t = (1-i/9)**2;
        await pointer.evaluate((el, [left,top,i]) => {
          el.style.left=left+"px";
          el.style.top=top+"px";
          el.style.opacity=Math.min(1,(i+1)/4);
          el.style.transform=i===9 ? "scale(.79)" : "";
        }, [x+ (x>1030 ? -1:1)*65*t,y+(y>300?-1:1)*38*t,i]);
        await frame(i===9 ? 110 : 42);
      }
      await pointer.evaluate(el=>el.remove());
      await button.click();
    };
    await sequence(frame, press);
    execFileSync("img2webp", [...args, "-o", join(media, name + suffix + ".webp")]);
  } finally {
    rmSync(tmp,{recursive:true, force:true});
  }
}

async function panel(page, title, caption, color, texture) {
  await page.evaluate(({title,caption}) => {
    const card = document.createElement("section");
    card.id = "repo-panel";
    card.innerHTML = '<div class="copy"><div class="name"></div><div class="caption-line"></div></div>';
    card.querySelector(".name").append(document.getElementById("repo-logo"), title);
    card.querySelector(".caption-line").textContent=caption;
    card.append(document.getElementById("repo-sample"));
    document.body.prepend(card);
    window.scrollTo(0,0);
  }, {title,caption});
  await page.addStyleTag({content:`
    body,html {background:transparent!important}
    #repo-panel {position:relative;z-index:9999;isolation:isolate;display:grid;
      grid-template-columns:625px 1fr;align-items:center;width:1280px;height:524px;
      border-radius:30px;overflow:hidden;background:${color} url(assets/textures/${texture}.svg) center/cover}
    #repo-panel .copy {text-align:center;color:#24231f;padding-left:12px}
    #repo-panel .name {display:flex;align-items:center;justify-content:center;gap:12px;
      font:500 115px/1 var(--font-anthropic-serif);letter-spacing:-6px}
    #repo-logo {width:125px;height:115px;overflow:visible}
    #repo-panel .caption-line {font:450 24px/1.4 var(--font-anthropic-sans);letter-spacing:.4px;margin-top:18px;color:#514e47}
  `});
  await page.evaluate(async () => {
    await document.fonts.ready;
    await Promise.all([...document.querySelectorAll("#repo-sample img")].map(i => i.decode()));
  });
}


async function buttons(page, capture) {
  const labels = [
    ["mac", 118, "下载 Mac 版", "Get for Mac", "apple"],
    ["explore", 94, "在线体验", "Try it", "spark"],
    ["watch", 94, "看短片", "Play film", "play"],
    ["setup", 98, "首次使用", "Setup"],
    ["build", 106, "从源码构建", "Build"],
    ["issue", 98, "反馈问题", "Feedback"]
  ];
  await page.evaluate(labels => {
    const source = document.querySelector(".HeroIllustration__ctaGroup .buttonGroup");
    const icons = {
      apple: source.querySelector(".apple").outerHTML,
      spark: '<img src="assets/spark.svg" width="15" height="15" alt="">',
      play: document.querySelector(".hero-video-play svg").outerHTML
    };
    const group = document.createElement("div");
    group.id = "repo-actions";
    for (const [name,width,zh,en,icon] of labels) {
      for (const [lang,caption] of Object.entries({zh,en})) {
        const item = source.children[name === "mac" ? 0 : 1].cloneNode(false);
        item.id = name + "-" + lang;
        item.style.width = width + "px";
        item.innerHTML = (icons[icon] || "") + caption;
        group.append(item);
      }
    }
    document.body.replaceChildren(group);
  },labels);
  await page.addStyleTag({content:`
    #repo-actions {display:grid;grid-template-columns:repeat(2,180px);gap:16px;padding:24px}
    #repo-actions .btn {height:38px;font-size:14px;padding:0;gap:6px;font-weight:500}
    #repo-actions .btn:not(.secondary) {box-shadow:inset 0 0 0 1px #ffffff3d}
    #repo-actions .btn.secondary {background:#f5f4ed;color:var(--ink)}
    #repo-actions svg {width:15px;height:15px}
  `});
  for (const [name] of labels) {
    for (const lang of ["zh","en"]) await capture("buttons/"+name+"-"+lang,"#"+name+"-"+lang);
  }
}
