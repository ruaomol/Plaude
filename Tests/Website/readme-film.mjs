// Render the title sequence from the original landscape footage. Source
// masters stay outside the repository. Only the silent WebPs are published.
import { chromium } from "playwright";
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL, fileURLToPath } from "node:url";

const footage = process.argv[2];
if (!footage) throw new Error("Pass the directory containing the four landscape MP4s.");
const media = fileURLToPath(new URL("../../docs/media/", import.meta.url));
const temp = mkdtempSync(join(tmpdir(), "plaude-film-"));
const browser = await chromium.launch({args:["--mute-audio"]});
try {
  const page = await browser.newPage({ viewport: {width: 1000, height: 432}, reducedMotion:"reduce" });
  await page.goto(new URL("../../Web/Website/index.html", import.meta.url).href);
  await page.evaluate(() => {
    document.body.innerHTML = '<div id="scene"><video muted playsinline></video><div>Plaude</div></div>';
  });
  await page.addStyleTag({content: `
    html, body {margin:0;padding:0;background:transparent!important}
    #scene {position:fixed;inset:0;overflow:hidden;border-radius:24px;background:#faf9f5}
    #scene video {position:absolute;inset:0;object-fit:cover;object-position:center top;width:100%;height:100%}
    #scene div {position:absolute;top:49%;left:50%;transform:translate(-50%,-50%);
      font:500 96px/1 var(--font-anthropic-serif);letter-spacing:-.052em}
  `});
  await page.evaluate(() => document.fonts.ready);
  const args = [];
  let n = 0;
  const fps = 12;
  for (const [scene, start, count, color] of [
    ["rice", .15, 28, "#231d16"], ["umbrella", .65, 29, "#fffaf2"],
    ["brush", .81, 25, "#201c19"], ["tea", .4, 24, "#292014"]
  ]) {
    const url = pathToFileURL(join(footage, scene + ".mp4")).href;
    await page.evaluate(async ({url, color}) => {
      const v = document.querySelector("video");
      document.getElementById("scene").style.color = color;
      await new Promise((resolve, reject) => {
        v.onloadeddata = resolve;
        v.onerror = () => reject(new Error("Cannot open " + url));
        v.src = url;
      });
    }, {url, color});
    for (let i = 0; i < count; i++) {
      await page.evaluate(t => new Promise(resolve => {
        const v = document.querySelector("video");
        v.onseeked = resolve;
        v.currentTime = t;
      }), start + i / fps);
      const png = join(temp, "motion.png"), frame = join(temp, n + ".webp");
      await page.screenshot({path:png, omitBackground:true});
      execFileSync("cwebp", ["-quiet", "-q", "65", "-m", "4", png, "-o", frame]);
      if (!n) copyFileSync(frame, join(media, "title-still.webp"));
      const duration = Math.round((n+1)*1000/fps) - Math.round(n*1000/fps);
      args.push("-frame", frame, "+" + duration + "+0+0+0-b");
      n++;
    }
  }
  execFileSync("webpmux", [...args, "-loop", "0", "-bgcolor", "0,0,0,0", "-o", join(media,"title.webp")]);
} finally {
  await browser.close();
  rmSync(temp, {recursive:true, force:true});
}
