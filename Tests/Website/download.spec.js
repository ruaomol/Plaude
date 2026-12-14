import { expect, test } from "@playwright/test";
import fs from "node:fs";

const home = process.env.WEBSITE_URL ?? new URL("../../Web/Website/index.html", import.meta.url).href;
const plist = fs.readFileSync(new URL("../../Resources/Info.plist", import.meta.url), "utf8");
const version = plist.match(/<key>CFBundleShortVersionString<\/key>\s*<string>([^<]+)/)[1];
const release = "https://github.com/ruaomol/Plaude/releases/download/v" + version + "/";
const dmg = release + "Plaude.dmg";

test("the two READMEs and setup guides offer the same release assets", () => {
  for (const file of ["README.md", "README.en.md", "docs/START.md", "docs/START.en.md"]) {
    const content = fs.readFileSync(new URL("../../" + file, import.meta.url), "utf8");
    const links = content.match(/https:\/\/github\.com\/ruaomol\/Plaude\/releases\/[^\s")]+\.(?:dmg(?:\.sha256)?|zip)/g);
    expect([...new Set(links)].sort(), file).toEqual([dmg, dmg + ".sha256", release + "Plaude-Web.zip"].sort());
  }
});

test("all Mac downloads match the app version, including the checksum and setup guide", async ({page}) => {
  const missing = [];
  page.on("requestfailed", request => {
    if (!request.failure().errorText.includes("ABORT") && !request.failure().errorText.includes("cancelled"))
      missing.push(request.url());
  });
  page.on("pageerror", error => missing.push(error.message));
  for (const file of ["index", "work", "cuet", "duet", "skills", "resources", "design", "download"]) {
    await page.goto(new URL(file + ".html", home).href);
    const links = await page.locator('a[href$=".dmg"]').evaluateAll(a => a.map(l => l.href));
    expect(links.length, file).toBeGreaterThan(0);
    expect([...new Set(links)], file).toEqual([dmg]);
    expect(await page.locator('a[href*="/releases/latest/download/"]').count()).toBe(0);
  }
  await expect(page.locator('a[href$=".sha256"]')).toHaveAttribute("href", dmg + ".sha256");
  await expect(page.locator("main")).toContainText(version);
  for (const label of ["连接聊天模型", "模型 ID", "高级选项", "认识 Cuet", "开始使用"])
    await expect(page.locator("#setup")).toContainText(label);
  expect(missing).toEqual([]);
});
