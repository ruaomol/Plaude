import { defineConfig } from "@playwright/test";

export default defineConfig({
  testDir: ".",
  outputDir: "../../Artifacts/website/checks",
  workers: 2,
  timeout: 30000,
  use: { viewport: { width: 1440, height: 900 }, screenshot: "only-on-failure" },
  projects: ["chromium", "webkit"].map((browserName) => ({ name: browserName, use: { browserName } })),
});
