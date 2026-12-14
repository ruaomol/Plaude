import { expect, test } from "@playwright/test";
const home = process.env.WEBSITE_URL ?? new URL("../../Web/Website/index.html", import.meta.url).href;
const url = new URL("duet.html", home).href;

test("the original Duet overview opens the live workspace inline", async ({ page }) => {
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.goto(home);
  await page.getByRole("button", { name: "产品", exact: true }).hover();
  await page.locator("#products a[href='duet.html']").click();
  await expect(page).toHaveURL(/duet\.html$/);
  const overview = page.locator("#duet-overview");
  const experience = page.locator("#duet-experience");
  const demo = experience.locator(".duet-demo");
  const trigger = page.locator("#try-duet");
  const cards = overview.locator(".StoryCarousel-card:visible");
  await expect(cards).toHaveCount(6);
  await expect(overview.locator(".peek")).toHaveCount(6);
  await expect(experience).toBeHidden();
  const initialHeight = await overview.evaluate(el => el.offsetHeight);
  await trigger.press("Enter");
  await expect(experience).toBeVisible();
  await expect(demo).toHaveAttribute("data-preset", "spotlight");
  await expect(page.locator("#duet-experience-title")).toBeFocused();
  await expect(trigger).toHaveAttribute("aria-expanded", "true");
  await expect(page.locator("dialog[open], .StoryCarousel-dialog")).toHaveCount(0);
  expect(await overview.evaluate(el => el.offsetHeight)).toBe(initialHeight);
  expect(await page.evaluate(() => getComputedStyle(document.body).overflowY)).not.toBe("hidden");
  await expect(experience).toBeInViewport({ ratio: .5 });
  await page.locator("#duet-collapse").click();
  await expect(experience).toBeHidden();
  await expect(trigger).toBeFocused();
  await expect(trigger).toHaveAttribute("aria-expanded", "false");
  const tasks = overview.getByRole("button", { name: "跟进后台任务" });
  await tasks.click();
  await expect(demo).toHaveAttribute("data-preset", "tasks");
  await demo.getByRole("button", { name: "添加示例后台任务" }).click();
  await expect(demo.getByText("汇总本周渠道进展")).toBeVisible();
  await page.locator("#duet-collapse").click();
  await expect(tasks).toBeFocused();
  expect(errors).toEqual([]);
});

test("the mobile carousel is preserved and the inline demo respects reduced motion", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.goto(url);
  const experience = page.locator("#duet-experience");
  const demo = experience.locator(".duet-demo");
  await expect(page.locator(".StoryCarousel-card:visible")).toHaveCount(1);
  await expect(page.locator(".StoryCarousel-inlineByline")).toHaveText("认识 Duet");
  await page.getByRole("button", { name: "下一个场景" }).click();
  await expect(page.locator(".StoryCarousel-inlineByline")).toHaveText("切换频道");
  await page.locator("#try-duet").click();
  await expect(experience.locator(".duet-canvas")).toHaveCSS("animation-name", "none");
  await demo.getByRole("button", { name: "切换任务和制作面板" }).click();
  await expect(demo.locator(".task-top span").first()).toHaveCSS("font-size", "13px");
  await demo.getByRole("button", { name: "预览 整理大阪首日行程" }).click();
  await expect(demo.getByRole("region", { name:"大阪行程.md" })).toBeVisible();
  await expect(demo.locator(".duet-workbench")).toBeHidden();
  await page.keyboard.press("Escape");
  await expect(demo.locator(".duet-document")).toHaveCount(0);
  await expect(demo.getByRole("button", { name: "预览 整理大阪首日行程" })).toBeFocused();
  await page.keyboard.press("Escape");
  await expect(page.locator("#try-duet")).toBeFocused();
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBe(390);
});

test("returning mid-transition keeps previews, heading and controls in their own slots", async ({page}) => {
  await page.goto(url);
  await page.evaluate(() => document.fonts.ready);
  for (const [width,height] of [[1810,900],[1440,900],[1024,768],[834,720],[390,844]]) {
    await page.setViewportSize({width,height});
    const result = await page.evaluate(async () => {
      const paint = () => new Promise(resolve => requestAnimationFrame(resolve));
      await paint();
      await paint();
      const measure = () => Array.from(document.querySelectorAll(
        ".StoryCarousel-card:not([hidden]), #motion, .StoryCarousel-collageIntro"
      ), el => el.getBoundingClientRect());
      const before = measure();
      let overlaps = 0, shift = 0;
      for (const target of ["#try-duet", ".StoryCarousel-card:not([hidden]) > button", "#try-duet"]) {
        document.querySelector(target).click();
        await paint();
        document.querySelector("#duet-collapse").click();
        for (let frame=0; frame<8; frame++) {
          const boxes = measure();
          boxes.forEach((a,i) => {
            shift = Math.max(shift, Math.abs(a.x-before[i].x), Math.abs(a.y-before[i].y));
            for (const b of boxes.slice(i+1)) {
              if (a.left < b.right && a.right > b.left && a.top < b.bottom && a.bottom > b.top) overlaps++;
            }
          });
          await paint();
        }
      }
      return {shift, overlaps};
    });
    expect(result, String(width)).toEqual({shift:0, overlaps:0});
    await expect(page.locator("#duet-stage .duet-demo")).toHaveCount(0);
  }
});

test("task card keeps a single row aligned while the task changes state", async ({page}) => {
  await page.goto(url);
  const card = page.locator(".peek-tasks");
  await page.evaluate(() => document.fonts.ready);
  for (const width of [1800, 1440, 1024, 834]) {
    await page.setViewportSize({width,height:900});
    await expect(card.locator(".duet-task-row")).toHaveCount(1);
    const alignment = await card.evaluate(el => {
      const rect = s => el.querySelector(s).getBoundingClientRect();
      const centers = [".task-box",".task-top span",".task-top small",".task-eye"].map(s=>{
        const {top,height} = rect(s);
        return top + height/2;
      });
      return Math.max(...centers) - Math.min(...centers);
    });
    expect(alignment).toBeLessThan(1);
  }
  await expect(card.locator(".task-top small")).toHaveText("刚刚",{timeout:7500});
  await expect(card.locator(".duet-group-label")).toHaveText(/待查看\s*·\s*1/);
});

test("channel, thread, task, file and back preserve context in Duet", async ({page}) => {
  await page.goto(url);
  await page.locator("#try-duet").click();
  const stage = page.locator("#duet-stage");
  await stage.locator(".duet-sidebar").getByText("工作", {exact:true}).click();
  await expect(stage.locator(".duet-title-btn")).toContainText("评审");
  await stage.locator(".duet-sidebar").getByText("旅行规划").click();
  await stage.locator(".side-sessions").getByText("京都交通").click();
  await expect(stage.locator(".duet-thread")).toContainText("京都站");
  await stage.getByRole("tab",{name:"制作"}).click();
  await stage.getByText("京都交通.md").click();
  await expect(stage.getByRole("region")).toContainText("四条站");
  await stage.getByRole("button",{name:"在频道中打开"}).click();
  await expect(stage.locator(".duet-title-btn")).toContainText("京都交通");
  await stage.getByRole("tab",{name:"任务"}).click();
  await stage.getByRole("button",{name:"预览 整理大阪首日行程"}).click();
  await stage.getByRole("button",{name:"在频道中打开"}).click();
  await expect(stage.locator(".duet-title-btn")).toContainText("大阪行程");
  await page.getByRole("button",{name:"重播"}).click();
  await expect(page.locator("#duet-playback .duet-playback")).toHaveCount(1);
  await page.getByRole("button",{name:"暂停演示"}).click();
  await expect(stage.locator(".duet-demo")).toHaveClass(/still/);
});
