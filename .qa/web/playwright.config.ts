import { defineConfig, devices } from "@playwright/test";

const liveWidgetQa = process.env.WIDGET_LIVE_RETRY_QA === "true";

const chromiumProject = {
  name: "chromium",
  use: {
    ...devices["Desktop Chrome"],
    viewport: { width: 1366, height: 900 }
  }
};

const responsiveProjects = [
  {
    name: "tablet",
    use: {
      ...devices["Desktop Chrome"],
      viewport: { width: 768, height: 1024 }
    }
  },
  {
    name: "phone",
    use: {
      browserName: "chromium" as const,
      viewport: { width: 375, height: 667 },
      deviceScaleFactor: 2,
      isMobile: true,
      hasTouch: true
    }
  },
  {
    name: "short-phone",
    use: {
      browserName: "chromium" as const,
      viewport: { width: 375, height: 430 },
      deviceScaleFactor: 2,
      isMobile: true,
      hasTouch: true
    }
  }
];

export default defineConfig({
  testDir: "./tests",
  timeout: 30_000,
  workers: process.env.PLAYWRIGHT_RESPONSIVE === "true" ? 1 : undefined,
  expect: {
    timeout: 10_000
  },
  retries: 0,
  reporter: [
    ["dot"],
    ["json", { outputFile: "test-results/results.json" }]
  ],
  use: {
    baseURL: process.env.BASE_URL || "http://localhost:4000",
    actionTimeout: 10_000,
    navigationTimeout: 20_000,
    screenshot: liveWidgetQa ? "off" : "only-on-failure",
    trace: liveWidgetQa ? "off" : "retain-on-failure",
    video: "off"
  },
  projects:
    process.env.PLAYWRIGHT_RESPONSIVE === "true"
      ? [chromiumProject, ...responsiveProjects]
      : [chromiumProject]
});
