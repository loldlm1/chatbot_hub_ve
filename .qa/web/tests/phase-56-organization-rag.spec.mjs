import { expect, test } from "@playwright/test";

const RUN_PHASE_56_ORGANIZATION_RAG =
  process.env.PHASE56_ORGANIZATION_RAG_QA === "true";
const PLATFORM_URL =
  process.env.PLATFORM_URL ||
  process.env.BASE_URL ||
  "http://82.39.186.26:34160";
const ORGANIZATION_PUBLIC_ID =
  process.env.PHASE56_ORGANIZATION_PUBLIC_ID ||
  process.env.PHASE54_ORGANIZATION_PUBLIC_ID ||
  "";
const ORGANIZATION_WIDGET_TOKEN =
  process.env.PHASE56_ORGANIZATION_WIDGET_TOKEN ||
  process.env.PHASE54_ORGANIZATION_WIDGET_TOKEN ||
  "";
const TEST_PROMPT =
  process.env.PHASE56_ORGANIZATION_RAG_PROMPT ||
  "Busco zapatos rojos disponibles en el mall.";
const FORBIDDEN_PRODUCT_TEXT = process.env.PHASE56_FORBIDDEN_ORG_PRODUCT_TEXT || "";

test.skip(
  !RUN_PHASE_56_ORGANIZATION_RAG ||
    !ORGANIZATION_PUBLIC_ID ||
    !ORGANIZATION_WIDGET_TOKEN,
  "set PHASE56_ORGANIZATION_RAG_QA=true and organization widget fixture env to run",
);
test.use({ screenshot: "off", trace: "off", video: "off" });

function safeDiagnostic(value) {
  return value
    .replace(
      /(?:aapv_(?:wgt|int|adm)|aap_org_wgt)_[A-Za-z0-9_-]+/g,
      "[redacted-token]",
    )
    .replace(/Bearer\s+\S+/gi, "Bearer [redacted]")
    .replace(/https?:\/\/[^\s"')]+/g, (url) => {
      try {
        const parsed = new URL(url);
        return `${parsed.origin}${parsed.pathname}`;
      } catch {
        return "[redacted-url]";
      }
    })
    .slice(0, 240);
}

function expectPublicSafe(content) {
  expect(content).not.toMatch(
    /(?:aapv_(?:wgt|int|adm)|aap_org_wgt)_[A-Za-z0-9_-]{12,}/i,
  );
  expect(content).not.toMatch(/\bBearer\s+[A-Za-z0-9._~+\/=-]{8,}/i);
  expect(content).not.toMatch(
    /authorization|provider_request|provider_response|raw_prompt/i,
  );
  expect(content).not.toMatch(/hidden_reasoning|reasoning_details/i);
}

function captureWidgetDiagnostics(page) {
  const diagnostics = {
    consoleErrors: [],
    pageErrors: [],
    requestFailures: [],
  };

  page.on("console", (message) => {
    if (message.type() !== "error") return;

    const source = message.location().url || "";
    if (source.includes("/widget/") || source.includes("/api/v1/organization_widget/")) {
      diagnostics.consoleErrors.push(safeDiagnostic(message.text()));
    }
  });

  page.on("pageerror", (error) => {
    diagnostics.pageErrors.push(safeDiagnostic(error.message));
  });

  page.on("requestfailed", (request) => {
    const pathname = new URL(request.url()).pathname;

    if (
      pathname.includes("/widget/") ||
      pathname.includes("/api/v1/organization_widget/")
    ) {
      diagnostics.requestFailures.push(
        `${request.method()} ${pathname} ${safeDiagnostic(
          request.failure()?.errorText || "request_failed",
        )}`,
      );
    }
  });

  return diagnostics;
}

test("phase 56 organization widget respects scoped RAG retrieval", async ({
  page,
}) => {
  test.setTimeout(120_000);

  const diagnostics = captureWidgetDiagnostics(page);
  const statuses = { config: [], sessionCreate: [], turnStream: [] };

  page.on("response", (response) => {
    const request = response.request();
    const pathname = new URL(response.url()).pathname;

    if (
      request.method() === "GET" &&
      pathname === "/api/v1/organization_widget/config"
    ) {
      statuses.config.push(response.status());
    } else if (
      request.method() === "POST" &&
      pathname === "/api/v1/organization_widget/sessions"
    ) {
      statuses.sessionCreate.push(response.status());
    } else if (
      request.method() === "POST" &&
      pathname.endsWith("/turns/stream")
    ) {
      statuses.turnStream.push(response.status());
    }
  });

  const configResponsePromise = page.waitForResponse(
    (response) =>
      response.request().method() === "GET" &&
      response.url().includes("/api/v1/organization_widget/config"),
    { timeout: 20_000 },
  );

  await page.goto(PLATFORM_URL, { waitUntil: "domcontentloaded" });

  await page.evaluate(
    ({ organizationPublicId, token, platformUrl }) => {
      const script = document.createElement("script");
      script.src = `${platformUrl}/widget/v1/embed.js`;
      script.dataset.platformOrigin = platformUrl;
      script.dataset.organizationPublicId = organizationPublicId;
      script.dataset.widgetToken = token;
      document.body.appendChild(script);
    },
    {
      organizationPublicId: ORGANIZATION_PUBLIC_ID,
      token: ORGANIZATION_WIDGET_TOKEN,
      platformUrl: PLATFORM_URL,
    },
  );

  const configResponse = await configResponsePromise;
  expect(configResponse.status()).toBe(200);

  await page
    .locator('script[src*="/widget/v1/embed.js"][data-organization-public-id]')
    .evaluate((element) => element.setAttribute("data-widget-token", "[redacted]"));

  const iframe = page.locator(
    'iframe[src*="/widget/v1/frame"][src*="organization_public_id"]',
  );
  await expect(iframe).toBeVisible();
  const iframeSrc = await iframe.getAttribute("src");
  expect(iframeSrc).toContain("widget_kind=organization");
  expect(iframeSrc).toContain(
    `organization_public_id=${encodeURIComponent(ORGANIZATION_PUBLIC_ID)}`,
  );
  expect(iframeSrc).not.toContain(ORGANIZATION_WIDGET_TOKEN);

  const frame = page.frameLocator(
    'iframe[src*="/widget/v1/frame"][src*="organization_public_id"]',
  );
  await expect(frame.locator(".aapv-launcher")).toBeVisible();
  await frame.locator(".aapv-launcher").click();
  await expect(frame.locator(".aapv-panel")).toBeVisible();

  const assistantCount = await frame.locator(".aapv-message--assistant").count();
  await frame.locator("#aapv-message-input").fill(TEST_PROMPT);
  await frame.locator(".aapv-send").click();

  const assistant = frame
    .locator(".aapv-message--assistant")
    .nth(assistantCount);

  await expect(assistant).toBeVisible({ timeout: 120_000 });
  await expect
    .poll(async () => assistant.locator(".aapv-product-card").count(), {
      message: "organization widget renders scoped product cards",
      timeout: 120_000,
    })
    .toBeGreaterThan(0);
  await expect(frame.locator("#aapv-message-input")).toBeEnabled({
    timeout: 120_000,
  });

  const frameHtml = await frame
    .locator("body")
    .evaluate(() => document.documentElement.innerHTML);

  expectPublicSafe(frameHtml);
  if (FORBIDDEN_PRODUCT_TEXT) expect(frameHtml).not.toContain(FORBIDDEN_PRODUCT_TEXT);

  expect(statuses.config).toContain(200);
  expect(statuses.sessionCreate).toEqual([201]);
  expect(statuses.turnStream).toEqual([200]);
  expect(diagnostics.consoleErrors).toEqual([]);
  expect(diagnostics.pageErrors).toEqual([]);
  expect(diagnostics.requestFailures).toEqual([]);

  console.log(
    `phase56_organization_rag ${JSON.stringify({
      organizationPublicId: ORGANIZATION_PUBLIC_ID,
      productCardCount: await assistant.locator(".aapv-product-card").count(),
      requestStatuses: statuses,
      consoleErrorCount: diagnostics.consoleErrors.length,
      pageErrorCount: diagnostics.pageErrors.length,
      requestFailureCount: diagnostics.requestFailures.length,
    })}`,
  );
});
