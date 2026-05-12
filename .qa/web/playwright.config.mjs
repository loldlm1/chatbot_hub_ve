import { defineConfig, devices } from "@playwright/test";

export default defineConfig({
  testDir: "./tests",
  timeout: 30_000,
  expect: {
    timeout: 10_000
  },
  retries: 0,
  reporter: [["line"]],
  use: {
    actionTimeout: 10_000,
    navigationTimeout: 20_000,
    screenshot: "only-on-failure",
    trace: "off",
    video: "off"
  },
  projects: [
    {
      name: "chromium",
      use: {
        ...devices["Desktop Chrome"],
        viewport: { width: 1366, height: 900 }
      }
    },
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
        ...devices["iPhone SE"]
      }
    },
    {
      name: "short-phone",
      use: {
        ...devices["iPhone SE"],
        viewport: { width: 375, height: 430 }
      }
    }
  ]
});
