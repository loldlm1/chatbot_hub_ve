import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://82.39.186.26:34159/";

const iframeLocator = (page) => page.locator('iframe[src*="/widget/v1/frame"]');
const frameLocator = (page) => page.frameLocator('iframe[src*="/widget/v1/frame"]');

async function boxFor(locator) {
  const box = await locator.boundingBox();
  expect(box).toBeTruthy();
  return box;
}

test("staging storefront renders a healthy Hub widget shell", async ({ page }, testInfo) => {
  const project = testInfo.project.name;
  const viewport = page.viewportSize() || { width: 1366, height: 900 };

  const configResponsePromise = page.waitForResponse(
    (response) =>
      response.request().method() === "GET" &&
      response.url().includes("/api/v1/widget/config"),
    { timeout: 20_000 }
  );

  await page.goto(BASE_URL, { waitUntil: "domcontentloaded" });

  const script = page.locator('script[src*="/widget/v1/embed.js"]');
  await expect(script).toHaveCount(1);
  await expect(script).toHaveAttribute("data-tenant-public-id", /^ten_/);
  expect(
    await script.evaluate((element) => {
      const token = element.getAttribute("data-widget-token");
      element.setAttribute("data-widget-token", "[redacted]");
      return token?.startsWith("chv_wgt_");
    }),
    "widget token attribute is present and type-scoped"
  ).toBe(true);

  const configResponse = await configResponsePromise;
  expect(configResponse.status(), "Hub widget config status").toBe(200);

  const iframe = iframeLocator(page);
  await expect(iframe).toHaveCount(1);
  await expect(iframe).toBeVisible();

  const frame = frameLocator(page);
  await expect(frame.locator(".chv-launcher")).toBeVisible();

  const closedBox = await boxFor(iframe);
  expect(closedBox.width, "closed launcher width").toBeLessThanOrEqual(96);
  expect(closedBox.height, "closed launcher height").toBeLessThanOrEqual(96);

  if (project === "chromium" || project === "tablet") {
    await frame.locator(".chv-launcher").hover();
    await expect
      .poll(async () => (await boxFor(iframe)).width, { message: "desktop/tablet hover expands launcher" })
      .toBeGreaterThan(180);
  }

  await frame.locator(".chv-launcher").click();
  await expect(frame.locator(".chv-panel")).toBeVisible();

  const promptCount = await frame.locator(".chv-prompt").count();
  expect(promptCount, "Hub-controlled prompts").toBeGreaterThan(0);

  const panelRadius = await frame.locator(".chv-panel").evaluate((element) => {
    return Number.parseFloat(window.getComputedStyle(element).borderTopLeftRadius);
  });
  expect(panelRadius, "open panel radius").toBeGreaterThan(0);

  const openBox = await boxFor(iframe);

  if (project === "phone" || project === "short-phone") {
    expect(openBox.width, "phone sheet width").toBeLessThanOrEqual(viewport.width);
    expect(openBox.height, "phone sheet height").toBeLessThanOrEqual(viewport.height);
  } else {
    expect(openBox.width, "desktop/tablet panel width").toBeLessThanOrEqual(430);
    expect(openBox.height, "desktop/tablet panel height").toBeLessThanOrEqual(700);
  }

  const composerBox = await boxFor(frame.locator(".chv-composer"));
  expect(composerBox.y + composerBox.height, "composer stays inside viewport").toBeLessThanOrEqual(
    viewport.height + 1
  );

  await page.evaluate(() => {
    window.history.pushState({}, "", `${window.location.pathname}?chv_smoke=1`);
  });
  await page.waitForTimeout(300);

  await expect(iframeLocator(page)).toHaveCount(1);
  await expect(frameLocator(page).locator(".chv-panel")).toBeVisible();
});
