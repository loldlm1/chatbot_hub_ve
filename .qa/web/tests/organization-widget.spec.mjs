import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "https://localhost:4443";
const ORGANIZATION_PUBLIC_ID = process.env.PHASE54_ORGANIZATION_PUBLIC_ID || "";
const ORGANIZATION_WIDGET_TOKEN = process.env.PHASE54_ORGANIZATION_WIDGET_TOKEN || "";

const iframeLocator = (page) =>
  page.locator('iframe[src*="/widget/v1/frame"][src*="organization_public_id"]');

const frameLocator = (page) =>
  page.frameLocator('iframe[src*="/widget/v1/frame"][src*="organization_public_id"]');

test("organization widget answers from scoped organization catalog", async ({ page }) => {
  test.skip(!ORGANIZATION_PUBLIC_ID || !ORGANIZATION_WIDGET_TOKEN, "organization widget fixture is required");
  test.setTimeout(45_000);

  const statuses = {
    config: [],
    session: [],
    turnStream: []
  };

  page.on("response", (response) => {
    const request = response.request();
    const pathname = new URL(response.url()).pathname;

    if (request.method() === "GET" && pathname === "/api/v1/organization_widget/config") {
      statuses.config.push(response.status());
    } else if (request.method() === "POST" && pathname === "/api/v1/organization_widget/sessions") {
      statuses.session.push(response.status());
    } else if (request.method() === "POST" && pathname.endsWith("/turns/stream")) {
      statuses.turnStream.push(response.status());
    }
  });

  const configResponsePromise = page.waitForResponse(
    (response) =>
      response.request().method() === "GET" &&
      response.url().includes("/api/v1/organization_widget/config"),
    { timeout: 15_000 }
  );

  await page.goto(BASE_URL, { waitUntil: "domcontentloaded" });

  await page.evaluate(
    ({ organizationPublicId, token }) => {
      const script = document.createElement("script");
      script.src = `${window.location.origin}/widget/v1/embed.js`;
      script.dataset.organizationPublicId = organizationPublicId;
      script.dataset.widgetToken = token;
      script.dataset.platformOrigin = window.location.origin;
      document.body.appendChild(script);
    },
    {
      organizationPublicId: ORGANIZATION_PUBLIC_ID,
      token: ORGANIZATION_WIDGET_TOKEN
    }
  );

  const configResponse = await configResponsePromise;
  expect(configResponse.status()).toBe(200);

  const iframe = iframeLocator(page);
  await expect(iframe).toBeVisible();
  const iframeSrc = await iframe.getAttribute("src");
  expect(iframeSrc).toContain("widget_kind=organization");
  expect(iframeSrc).toContain(`organization_public_id=${encodeURIComponent(ORGANIZATION_PUBLIC_ID)}`);
  expect(iframeSrc).not.toContain(ORGANIZATION_WIDGET_TOKEN);

  const frame = frameLocator(page);
  await expect(frame.locator(".aapv-launcher")).toBeVisible();
  await frame.locator(".aapv-launcher").click();
  await expect(frame.locator(".aapv-panel")).toBeVisible();

  await frame.locator("#aapv-message-input").fill("Busco zapatos rojos");
  await frame.locator(".aapv-send").click();

  await expect
    .poll(async () => frame.locator(".aapv-product-card").count(), {
      message: "organization widget renders product cards",
      timeout: 20_000
    })
    .toBeGreaterThan(0);

  await expect(frame.locator(".aapv-product-card__title", { hasText: "Zapatos rojos" })).toBeVisible();
  await expect(frame.locator("#aapv-message-input")).toBeEnabled({ timeout: 20_000 });

  const storageKeys = await page.evaluate(() =>
    Array.from({ length: window.localStorage.length }, (_value, index) => window.localStorage.key(index))
      .filter(Boolean)
      .sort()
  );

  expect(storageKeys.some((key) => key.startsWith(`aapv:session:organization:${ORGANIZATION_PUBLIC_ID}:`))).toBe(true);
  expect(storageKeys.some((key) => key.startsWith(`aapv:session:${ORGANIZATION_PUBLIC_ID}:`))).toBe(false);

  expect(statuses.config).toEqual([200]);
  expect(statuses.session).toEqual([201]);
  expect(statuses.turnStream).toEqual([200]);
});
