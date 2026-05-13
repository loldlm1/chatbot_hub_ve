import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://82.39.186.26:34159/";
const HUB_URL = process.env.HUB_URL || "http://82.39.186.26:34160";
const TENANT_PUBLIC_ID = process.env.TENANT_PUBLIC_ID || "ten_g6PuNsp2Cjaz4cpT";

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
  await expect(frame.locator(".chv-assistant-glyph")).toBeVisible();

  const closedBox = await boxFor(iframe);
  expect(closedBox.width, "closed launcher width").toBeLessThanOrEqual(96);
  expect(closedBox.height, "closed launcher height").toBeLessThanOrEqual(96);

  if (project === "chromium") {
    await frame.locator(".chv-launcher").hover();
    await expect
      .poll(async () => (await boxFor(iframe)).width, { message: "desktop hover expands launcher" })
      .toBeGreaterThan(180);

    const expandedBox = await boxFor(iframe);
    expect(Math.abs(expandedBox.y - closedBox.y), "desktop hover does not shift launcher vertically").toBeLessThanOrEqual(1);

    const titleBox = await boxFor(frame.locator(".chv-launcher__text"));
    const statusBox = await boxFor(frame.locator(".chv-launcher__meta"));
    const titleCenter = titleBox.x + titleBox.width / 2;
    const statusCenter = statusBox.x + statusBox.width / 2;
    expect(Math.abs(titleCenter - statusCenter), "expanded status is centered under title").toBeLessThanOrEqual(5);
  } else if (project === "tablet") {
    await frame.locator(".chv-launcher").hover();
    await page.waitForTimeout(250);
    const tabletHoverBox = await boxFor(iframe);
    expect(tabletHoverBox.width, "tablet hover remains compact").toBeLessThanOrEqual(96);
    expect(tabletHoverBox.height, "tablet hover remains compact").toBeLessThanOrEqual(96);
  }

  await frame.locator(".chv-launcher").click();
  await expect(frame.locator(".chv-panel")).toBeVisible();

  if (project === "phone" || project === "short-phone") {
    const composerAutofocused = await frame.locator("#chv-message-input").evaluate((element) => {
      return document.activeElement === element;
    });
    expect(composerAutofocused, "phone does not auto-focus composer on open").toBe(false);
  }

  const promptCount = await frame.locator(".chv-prompt").count();
  expect(promptCount, "Hub-controlled prompts").toBeGreaterThan(0);

  const panelRadius = await frame.locator(".chv-panel").evaluate((element) => {
    return Number.parseFloat(window.getComputedStyle(element).borderTopLeftRadius);
  });
  expect(panelRadius, "open panel radius").toBeGreaterThan(0);

  const panelShadow = await frame.locator(".chv-panel").evaluate((element) => {
    return window.getComputedStyle(element).boxShadow;
  });
  expect(panelShadow, "open panel avoids clipped square shadow").toBe("none");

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

  await frameLocator(page).locator("[data-action='close']").click();
  await expect(frameLocator(page).locator(".chv-launcher")).toBeVisible();
  await expect
    .poll(async () => (await boxFor(iframeLocator(page))).width, { message: "close returns to compact shell" })
    .toBeLessThanOrEqual(96);
  expect((await boxFor(iframeLocator(page))).height, "closed shell height after close").toBeLessThanOrEqual(96);
});

test("staging preview exposes unread badge and product card rendering", async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== "chromium", "direct preview rendering check runs once");

  await page.addInitScript(({ tenantPublicId }) => {
    window.localStorage.setItem(
      `chv:ui:${tenantPublicId}:preview`,
      JSON.stringify({ open: false, unreadCount: 1, ts: Date.now() })
    );
  }, { tenantPublicId: TENANT_PUBLIC_ID });

  await page.goto(`${HUB_URL}/widget/v1/frame?tenant_public_id=${TENANT_PUBLIC_ID}&preview=true`, {
    waitUntil: "domcontentloaded"
  });

  await expect(page.locator(".chv-launcher")).toBeVisible();
  await expect(page.locator(".chv-launcher__badge")).toHaveText("1");
  await expect(page.locator(".chv-assistant-glyph").first()).toBeVisible();

  await page.locator(".chv-launcher").click();
  await expect(page.locator(".chv-panel")).toBeVisible();
  await expect(page.locator(".chv-launcher__badge")).toHaveCount(0);

  await expect(page.locator(".chv-prompt").first()).toHaveText("Vista previa de 3 productos");
  await page.locator("#chv-message-input").fill("Vista previa de 5 productos");
  await page.locator(".chv-send").click();
  await expect(page.locator(".chv-message--assistant").last().locator(".chv-product-card")).toHaveCount(5);
  await expect(page.locator(".chv-message--assistant").last().locator(".chv-product-card__action")).toHaveCount(5);
  await expect(page.locator(".chv-message--assistant").last().locator(".chv-product-card").first()).toContainText("Camiseta casual");
});
