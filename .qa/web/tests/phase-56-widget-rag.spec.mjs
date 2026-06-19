import { expect, test } from "@playwright/test";

const RUN_PHASE_56_WIDGET_RAG = process.env.PHASE56_WIDGET_RAG_QA === "true";
const STORE_URL =
  process.env.WIDGET_ORIGIN ||
  process.env.BASE_URL ||
  "http://82.39.186.26:34159";
const TENANT_PUBLIC_ID =
  process.env.WIDGET_TENANT_PUBLIC_ID ||
  process.env.TENANT_PUBLIC_ID ||
  "ten_b_4zorHBybq1pf-v";
const TEST_PROMPT =
  process.env.PHASE56_WIDGET_RAG_PROMPT ||
  "Busco una franela basica de algodon en oferta. Muestrame una opcion del catalogo.";

test.skip(
  !RUN_PHASE_56_WIDGET_RAG,
  "set PHASE56_WIDGET_RAG_QA=true for the opt-in live widget RAG smoke",
);
test.use({ screenshot: "off", trace: "off", video: "off" });

function safeDiagnostic(value) {
  return value
    .replace(/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/g, "[redacted-token]")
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
  expect(content).not.toMatch(/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]{12,}/i);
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
    if (source.includes("/widget/") || source.includes("/api/v1/widget/")) {
      diagnostics.consoleErrors.push(safeDiagnostic(message.text()));
    }
  });

  page.on("pageerror", (error) => {
    diagnostics.pageErrors.push(safeDiagnostic(error.message));
  });

  page.on("requestfailed", (request) => {
    const pathname = new URL(request.url()).pathname;

    if (pathname.includes("/widget/") || pathname.includes("/api/v1/widget/")) {
      diagnostics.requestFailures.push(
        `${request.method()} ${pathname} ${safeDiagnostic(
          request.failure()?.errorText || "request_failed",
        )}`,
      );
    }
  });

  return diagnostics;
}

test("phase 56 tenant widget returns RAG product cards safely", async ({
  page,
}) => {
  test.setTimeout(120_000);

  const diagnostics = captureWidgetDiagnostics(page);
  const statuses = { config: [], sessionCreate: [], turnStream: [] };

  page.on("response", (response) => {
    const request = response.request();
    const pathname = new URL(response.url()).pathname;

    if (request.method() === "GET" && pathname === "/api/v1/widget/config") {
      statuses.config.push(response.status());
    } else if (
      request.method() === "POST" &&
      pathname === "/api/v1/widget/sessions"
    ) {
      statuses.sessionCreate.push(response.status());
    } else if (
      request.method() === "POST" &&
      pathname.endsWith("/turns/stream")
    ) {
      statuses.turnStream.push(response.status());
    }
  });

  await page.goto(STORE_URL, { waitUntil: "domcontentloaded" });

  const embed = page.locator('script[src*="/widget/v1/embed.js"]');
  await expect(embed).toHaveCount(1);
  await expect(embed).toHaveAttribute("data-tenant-public-id", TENANT_PUBLIC_ID);

  expect(
    await embed.evaluate((element) => {
      const token = element.getAttribute("data-widget-token");
      element.setAttribute("data-widget-token", "[redacted]");
      return token?.startsWith("aapv_wgt_");
    }),
    "storefront embed provides only a low-privilege widget token",
  ).toBe(true);

  const frame = page.frameLocator('iframe[src*="/widget/v1/frame"]');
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
    .poll(async () => (await assistant.textContent())?.trim().length || 0, {
      message: "assistant response becomes non-empty",
      timeout: 120_000,
    })
    .toBeGreaterThan(0);
  await expect
    .poll(async () => assistant.locator(".aapv-product-card").count(), {
      message: "assistant renders catalog-backed product cards",
      timeout: 120_000,
    })
    .toBeGreaterThan(0);
  await expect(frame.locator("#aapv-message-input")).toBeEnabled({
    timeout: 120_000,
  });

  const sessionId = await frame
    .locator("body")
    .evaluate((_body, tenantPublicId) => {
      const prefix = `aapv:session:${tenantPublicId}:`;
      const keys = Array.from(
        { length: window.localStorage.length },
        (_value, index) => window.localStorage.key(index),
      );

      return (
        keys
          .filter(Boolean)
          .filter((key) => key.startsWith(prefix))
          .map((key) => window.localStorage.getItem(key))
          .find((value) => value?.startsWith("chat_sess_")) || null
      );
    }, TENANT_PUBLIC_ID);

  const frameHtml = await frame
    .locator("body")
    .evaluate(() => document.documentElement.innerHTML);

  expectPublicSafe(frameHtml);
  expect(sessionId).toMatch(/^chat_sess_/);
  expect(statuses.config).toContain(200);
  expect(statuses.sessionCreate).toEqual([201]);
  expect(statuses.turnStream).toEqual([200]);
  expect(diagnostics.consoleErrors).toEqual([]);
  expect(diagnostics.pageErrors).toEqual([]);
  expect(diagnostics.requestFailures).toEqual([]);

  console.log(
    `phase56_widget_rag ${JSON.stringify({
      tenantPublicId: TENANT_PUBLIC_ID,
      sessionId,
      productCardCount: await assistant.locator(".aapv-product-card").count(),
      requestStatuses: statuses,
      consoleErrorCount: diagnostics.consoleErrors.length,
      pageErrorCount: diagnostics.pageErrors.length,
      requestFailureCount: diagnostics.requestFailures.length,
    })}`,
  );
});
