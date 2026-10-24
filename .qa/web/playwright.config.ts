import { defineConfig, devices } from "@playwright/test";

const baseURL = process.env.BASE_URL || "https://localhost:4443";
for (const value of [baseURL, ...["PLATFORM_URL", "WIDGET_ORIGIN", "STOREFRONT_URL"].map(name => process.env[name]).filter(Boolean)]) {
  const url = new URL(value!);
  if (url.protocol !== "https:" || !["localhost", "127.0.0.1"].includes(url.hostname) || url.username || url.password || url.search || url.hash) {
    throw new Error("Browser QA requires explicit owned loopback HTTPS URLs without credentials or query parameters");
  }
}
const spki = process.env.LOCAL_HTTPS_SPKI;
if (spki && !/^[A-Za-z0-9+/]{43}=$/.test(spki)) throw new Error("Invalid owned certificate SPKI pin");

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
    baseURL,
    actionTimeout: 10_000,
    navigationTimeout: 20_000,
    screenshot: "off",
    trace: "off",
    video: "off",
    launchOptions: {
      ...(process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH ? {executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH} : {}),
      ...(spki ? {args: [`--ignore-certificate-errors-spki-list=${spki}`]} : {})
    }
  },
  projects:
    process.env.PLAYWRIGHT_RESPONSIVE === "true"
      ? [chromiumProject, ...responsiveProjects]
      : [chromiumProject]
});
