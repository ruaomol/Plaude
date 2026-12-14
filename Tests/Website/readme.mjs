// Capture the website's own Mac, Cuet and Duet examples for GitHub.
import { chromium } from "playwright";
import { fileURLToPath } from "node:url";

const root = new URL("../../Web/Website/", import.meta.url);
const out = name => fileURLToPath(new URL("../../docs/media/" + name + ".png", import.meta.url));
const browser = await chromium.launch({ args: ["--mute-audio"] });
try {
  const page = await browser.newPage({
    viewport: { width: 1280, height: 810 }, deviceScaleFactor: 1.5, reducedMotion: "reduce"
  });
  async function open(file) {
    await page.goto(new URL(file, root).href);
    await page.evaluate(() => document.fonts.ready);
  }
  async function capture(name, selector) {
    await page.locator(selector).screenshot({ path: out(name), animations: "disabled", omitBackground: true });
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
  await capture("overview", "#repo-cover");

  // Render both calls to action using the same styles as the product tour.
  await page.addStyleTag({ content: `
    body > :not(#repo-actions) { display:none!important }
    #repo-actions { display:flex; gap:12px; padding:30px }
    #repo-actions .btn { width:144px; height:40px }
    #repo-actions .btn:first-child { box-shadow:inset 0 0 0 1px #ffffff35 }
  ` });
  for (const [locale, install, trial] of [["zh", "下载 Mac 版", "体验网页版"], ["en", "Get for Mac", "Try the demo"]]) {
    await page.evaluate(([install, trial]) => {
      document.querySelector("#repo-actions")?.remove();
      const group = document.querySelector(".HeroIllustration__ctaGroup .buttonGroup").cloneNode(true);
      group.id = "repo-actions";
      group.firstElementChild.lastChild.textContent = install;
      group.lastElementChild.textContent = trial;
      document.body.prepend(group);
    }, [install, trial]);
    await capture("buttons/download-" + locale, "#repo-actions .btn:first-child");
    await capture("buttons/web-" + locale, "#repo-actions .btn:last-child");
  }

  await open("cuet.html");
  await page.locator("#tab-frame").click();
  await capture("cuet", ".scene-stage");

  await open("duet.html");
  await page.locator("#try-duet").click();
  await page.locator("#duet-experience .duet-demo").waitFor();
  await capture("duet", ".duet-canvas");
} finally {
  await browser.close();
}
