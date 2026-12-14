import { test, expect } from "@playwright/test";

const url = process.env.WEBSITE_URL ?? new URL("../../Web/Website/index.html", import.meta.url).href;
const errors = new WeakMap();

test.beforeEach(async ({ page }) => {
  const issues = [];
  errors.set(page, issues);
  page.on("pageerror", (e) => issues.push(e.message));
  page.on("response", (r) => {
    if (r.status() >= 400) issues.push(r.url());
  });
  page.on("request", (r) => {
    if (
      ["http:", "https:", "file:"].includes(new URL(r.url()).protocol) &&
      !r.url().startsWith(new URL(".", url).href)
    )
      issues.push("External request " + r.url());
  });
  await page.goto(url);
  await page.evaluate(() => document.fonts.ready);

});

test.afterEach(async ({ page }) => expect(errors.get(page)).toEqual([]));

test("Mac UI with a live budget, diff, teammates, skills and permissions",async({page})=>{
  await page.locator('.Hero-login a[href="work.html"]').click();
  await page.evaluate(()=>document.fonts.ready);
  const stage=page.locator("#stage");
  await expect(stage.locator(".mac")).toHaveCount(1);
  // Locator.click may scroll a sticky control into a different tour scene.
  // Use the actual visible hit point without scrolling the document.
  const tap = async key => {
    const button = stage.locator(`[data-action="${key}"]`).first();
    await expect(button).toBeEnabled();
    await expect(button).toBeInViewport();
    const point = await button.evaluate(async el => {
      const container = el.closest(".mac") ?? el;
      const animations = container.getAnimations({ subtree: true })
        .filter(animation => animation.effect.getTiming().iterations !== Infinity);
      await Promise.allSettled(animations.map(animation => animation.finished));
      const { x, y, width, height } = el.getBoundingClientRect();
      const cx = x + width / 2, cy = y + height / 2;
      if (!el.contains(document.elementFromPoint(cx, cy))) throw new Error(el.dataset.action + " obscured");
      return [cx, cy];
    });
    await page.mouse.click(...point);
  };
  await expect(page.locator("h1")).toHaveText("Plaude");
  await expect(page.locator("body")).not.toContainText(/屏幕共享|Android|手机|远程|\d+:\d{2} (AM|PM)/i);
  await expect(stage.locator('.sample')).toBeVisible();
  await tap("pause");
  await expect(stage.locator('.demo')).toHaveClass(/still/);
  await tap("pause");
  const slider=stage.locator("input[type=range]");
  await expect(slider).toBeVisible({timeout:8500});
  await expect(page.locator(".hero-video-loop")).toHaveAttribute('data-on','');
  await slider.press('ArrowRight');
  await expect(stage.locator(".budget b")).toHaveText("260 元");
  await tap('reset');
  await expect(stage.locator(".budget b")).toHaveText("270 元");
  await tap("fold");
  await expect(stage.locator(".sidebar")).toBeHidden();
  await tap("fold");
  await tap("mode:1");
  await tap("diff");
  await expect(stage.locator(".minus")).toBeHidden();
  await tap("diff");
  await expect(stage.locator(".minus")).toBeVisible();
  await tap("test");
  await expect(stage.locator(".diff")).toContainText("测试通过");
  await tap("mode:2");await tap("report:1");
  await expect(stage.locator(".report")).toContainText("网页搭档");
  await tap("mode:0");await tap("case:3");
  await tap("skill:1");await tap("trial");
  await expect(stage.locator(".trial-draft")).toContainText("开支");
  await expect(stage.locator(".bubble")).toHaveCount(0);
  await tap("submit");
  await expect(stage.locator(".panel")).toContainText("季度开支.xlsx");
  await page.locator("#approval").scrollIntoViewIfNeeded();
  const app=page.locator("#approval");
  await app.locator("[data-action=reject]").click();
  await expect(app.locator(".permission")).toContainText("保持原样");
  await app.locator('[data-action="case:4"]').click();
  await app.locator("[data-action=allow]").click();
  await expect(app.locator(".permission")).toContainText("已更新");
});

test("ink handoff and desktop feature rail in either direction",async({page})=>{
  await page.goto(new URL("work.html",url).href);
  await page.evaluate(()=>document.fonts.ready);
  const rail = page.locator("#rail button");
  await expect(rail).toHaveText(["对话","代码","协作","技能"]);
  await page.evaluate(()=>scrollTo(0,430));
  await expect.poll(()=>page.locator("[data-hero-swoop]").getAttribute("data-shown")).not.toBe("0.00");
  await page.locator("#heroIllustration a[href='#day']").click();
  await expect(page.locator("#rail")).toHaveClass(/present/);
  await expect.poll(()=>page.locator(".hero-video-loop").evaluate(el=>el.paused)).toBe(true);
  for(const i of [1,2,3,0]){
    await rail.nth(i).click();
    await expect(rail.nth(i)).toHaveAttribute('aria-current','true');
    await expect(page.locator("#stage .demo")).toHaveAttribute("data-example",String(i));
    await expect.poll(()=>page.evaluate(i=>{
      const selected=document.querySelectorAll(".cblock")[i].getBoundingClientRect();
      const top=parseFloat(getComputedStyle(document.documentElement).scrollPaddingTop);
      return Math.abs(selected.y+(selected.height-innerHeight-top)/2);
    },i)).toBeLessThan(3);
  }
});
test("skills use the project artwork and show the right prompts",async({page})=>{
  await page.goto(new URL("skills.html",url).href);
  const tiles=page.locator(".skill-grid button");
  await expect(tiles).toHaveCount(5);
  await tiles.first().scrollIntoViewIfNeeded();
  for(let i=0;i<5;i++){
    const item=tiles.nth(i);
    const name=await item.locator("span").evaluate(el=>el.firstChild.textContent);
    await item.click();
    await expect(page.locator("#guide-title")).toHaveText(name);
    await expect(page.locator("#guide .guide-body p").last()).toHaveText(/^“.+”$/);
    await page.keyboard.press("Escape");
  }
  await page.locator("#skills a[href='#trial']").click();
  await expect(page.locator("#skills-demo .mac")).toBeInViewport();
});

test("home navigation, feature notice and help search", async ({ page }) => {
  await expect(page.locator("#welcome")).toHaveText("今天想做点什么？");
  await expect(page.locator("main")).not.toContainText(/屏幕共享|远程|Android/);
  const product = page.locator("[aria-controls=products]");
  await product.focus();
  await page.keyboard.press("ArrowDown");
  await expect(page.locator("#products a").first()).toBeFocused();
  await page.keyboard.press("Escape");
  await expect(product).toBeFocused();
  await expect(page.locator(".NewsToast-toast")).toHaveAttribute("data-state","live");
  await expect(page.locator(".NewsToast-toast")).not.toContainText("预览");
  await page.locator(".NewsToast-close").click();
  await expect(page.locator(".NewsToast-toast")).toHaveCount(0);
  await page.locator(".faq summary").nth(1).click();
  await expect(page.locator(".faq details[open] summary")).toContainText("模型");
  for (const query of ["Cuet", "Duet", "权限"]) {
    await page.locator("footer input").fill(query);
    await page.locator("footer input").press("Enter");
    await expect(page.locator(".faq details[open]")).toHaveCount(1);
    await expect(page.locator(".faq details[open] summary")).toHaveText(new RegExp(query));
    if (query === "Cuet") {
      await expect(page.locator(".faq details[open]")).toContainText("开源版已内置 Cuet");
      await expect(page.locator(".faq")).not.toContainText(/尚未|预览|目前只提供/);
    }
  }
});

test("the Chinese short film plays inline with only its headline", async ({page})=>{
  await page.locator('#navigation a[href="design.html"]').click();
  await expect(page.locator(".HeroPictogram-content")).toHaveText("和 Plaude 一起");
  await expect(page.locator("#horizon")).not.toContainText(/00:24|声音素材署名|沙丘/);
  await page.locator(".Video-thumbnailOverlay").click();
  const video = page.locator("#horizon video");
  await expect(video).toHaveAttribute("src","assets/horizon.mp4");
  await expect.poll(() => video.evaluate(el=>el.currentTime)).toBeGreaterThan(0.1);
});

test("the Mac video opens and closes from the product page",async({page})=>{
  await page.goto(new URL("work.html",url).href);
  await page.locator(".hero-video-tile button").click();
  const video = page.locator("#movie video");
  await expect.poll(() => video.evaluate(el => el.currentTime)).toBeGreaterThan(0.1);
  await page.keyboard.press("Escape");
  await expect(video).not.toHaveAttribute("src");
});

test("Cuet offers a matching image, prompt and reply in each scene",async({page})=>{
  await page.locator('[aria-controls="capabilities-nav"]').hover();
  await page.locator('#capabilities-nav a[href="cuet.html"]').click();
  await expect(page.locator('h1')).toHaveText("随手问 Cuet");
  await expect(page.locator('main')).not.toContainText(/预览阶段|预录对话/);
  await page.locator('#tab-frame').click();
  for (const [key,frame] of [["pasture","07"],["rail","27"],["tug","21"]]) {
    await page.locator('[data-shot='+key+']').click();
    const photo = page.locator('.footage img');
    await expect(photo).toHaveAttribute('src','assets/examples/'+frame+'.webp');
    await photo.evaluate(el=>el.decode());
    const [question,reply] = await page.evaluate(k=>[CuetLines[k+"0"].text,CuetLines[k+"1"].text],key);
    await page.locator('.footage button').click();
    await expect(page.locator('.cuet-you')).toHaveText(question);
    await expect(page.locator('.cuet-reply')).toHaveText(reply,{timeout:8000});
    await page.locator('.cuet-bar [data-op=close]').click();
    await expect(page.locator('.footage button')).toBeFocused();
  }
});

test("responsive handoff, mobile menu and static motion preference", async ({ page }) => {
  await page.emulateMedia({ colorScheme: "dark", reducedMotion: "reduce" });
  await page.goto(new URL("work.html",url).href);
  for (const width of [320, 375, 390, 768, 980, 981, 1024, 1280, 1440, 1920]) {
    await page.setViewportSize({ width, height: 844 });
    await page.evaluate(
      () => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))),
    );
    const sizes = await page.evaluate(() => {
      const card = document.querySelector("#heroIllustration");
      return [document.documentElement.scrollWidth, card.scrollWidth - card.clientWidth];
    });
    expect(sizes).toEqual([width, 0]);
    await expect(page.locator("#day #narrow .n-case")).toHaveCount(4);
    await expect(page.locator("#day #narrow")).toBeVisible({ visible: width < 981 });
  }
  await page.setViewportSize({ width: 390, height: 844 });
  await expect(page.locator("#hero-slot .mac")).toBeVisible();
  await page.locator(".hamburger").click();
  await page.locator("[aria-controls=products]").click();
  await page.locator("#products a[href='work.html#bot']").click();
  await expect(page.locator("#day .n-case").nth(2)).toBeInViewport();
  await expect(page.locator(".hamburger")).toHaveAttribute("aria-expanded", "false");
  await page.locator("#approval").scrollIntoViewIfNeeded();
  await expect(page.locator("#approval .mac")).toBeVisible();
});
