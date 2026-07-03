import { expect, test, type ConsoleMessage, type Page } from "@playwright/test";

const LIVE_STAGING = process.env.WIDGET_LIVE_RETRY_QA === "true";
const STORE_URL =
  process.env.WIDGET_ORIGIN ||
  process.env.BASE_URL ||
  "http://82.39.186.26:34161/ve/es";
const TENANT_PUBLIC_ID =
  process.env.WIDGET_TENANT_PUBLIC_ID || "ten_b_4zorHBybq1pf-v";
const TEST_PROMPT =
  process.env.WIDGET_TEST_PROMPT ||
  "Necesito un martillo para reparaciones domesticas. Recomiendame una opcion disponible del catalogo, indica su precio y explica brevemente por que conviene.";

type SafeDiagnostics = {
  consoleErrors: string[];
  pageErrors: string[];
  requestFailures: string[];
};

type WidgetRequestStatuses = {
  config: number[];
  sessionCreate: number[];
  turnStream: number[];
};

function safeDiagnostic(value: string) {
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

function expectPublicWidgetSafe(value: string) {
  expect(value).not.toMatch(/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]{12,}/i);
  expect(value).not.toMatch(/\bBearer\s+[A-Za-z0-9._~+\/=-]{8,}/i);
  expect(value).not.toMatch(
    /OPENROUTER_API_KEY|authorization|provider_request|provider_response/i,
  );
  expect(value).not.toMatch(/hidden_reasoning|reasoning_details/i);
}

function consoleSource(message: ConsoleMessage) {
  const url = message.location().url;

  if (!url) {
    return "unknown";
  }

  try {
    const parsed = new URL(url);
    return `${parsed.origin}${parsed.pathname}`;
  } catch {
    return "unknown";
  }
}

function isWidgetSource(message: ConsoleMessage) {
  const url = message.location().url;

  if (!url) {
    return false;
  }

  try {
    const parsed = new URL(url);
    return (
      parsed.pathname.includes("/widget/") ||
      parsed.pathname.includes("/api/v1/widget/")
    );
  } catch {
    return false;
  }
}

function captureSafeDiagnostics(page: Page): SafeDiagnostics {
  const diagnostics: SafeDiagnostics = {
    consoleErrors: [],
    pageErrors: [],
    requestFailures: [],
  };

  page.on("console", (message) => {
    if (message.type() === "error" && isWidgetSource(message)) {
      diagnostics.consoleErrors.push(
        `${consoleSource(message)} ${safeDiagnostic(message.text())}`,
      );
    }
  });

  page.on("pageerror", (error) => {
    diagnostics.pageErrors.push(safeDiagnostic(error.message));
  });

  page.on("requestfailed", (request) => {
    const url = new URL(request.url());

    if (
      url.pathname.includes("/widget/") ||
      url.pathname.includes("/api/v1/widget/")
    ) {
      diagnostics.requestFailures.push(
        `${request.method()} ${url.pathname} ${safeDiagnostic(
          request.failure()?.errorText || "request_failed",
        )}`,
      );
    }
  });

  return diagnostics;
}

test("real storefront widget completes without ever exposing a retry CTA", async ({
  page,
}) => {
  test.skip(
    !LIVE_STAGING,
    "set WIDGET_LIVE_RETRY_QA=true for the live staging smoke",
  );
  test.setTimeout(120_000);

  const diagnostics = captureSafeDiagnostics(page);
  const statuses: WidgetRequestStatuses = {
    config: [],
    sessionCreate: [],
    turnStream: [],
  };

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
  await expect(embed).toHaveAttribute(
    "data-tenant-public-id",
    TENANT_PUBLIC_ID,
  );

  const frame = page.frameLocator('iframe[src*="/widget/v1/frame"]');
  await expect(frame.locator(".aapv-launcher")).toBeVisible();

  expect(
    await embed.evaluate((element) => {
      const token = element.getAttribute("data-widget-token");
      element.setAttribute("data-widget-token", "[redacted]");
      return token?.startsWith("aapv_wgt_");
    }),
    "storefront embed provides a low-privilege widget token",
  ).toBe(true);

  await frame.locator(".aapv-launcher").click();
  await expect(frame.locator(".aapv-panel")).toBeVisible();

  await frame.locator("body").evaluate((body) => {
    const retrySelector = "[data-action='retry-turn']";
    const markRetryObserved = () => {
      if (body.querySelector(retrySelector)) {
        body.setAttribute("data-aapv-live-retry-observed", "true");
      }
    };

    body.setAttribute("data-aapv-live-retry-observed", "false");
    markRetryObserved();

    const observer = new MutationObserver(markRetryObserved);
    observer.observe(body, {
      subtree: true,
      childList: true,
      attributes: true,
      attributeFilter: ["class", "disabled", "hidden"],
    });
  });

  const assistantCount = await frame.locator(".aapv-message--assistant").count();
  await frame.locator("#aapv-message-input").fill(TEST_PROMPT);
  await frame.locator(".aapv-send").click();

  const assistant = frame
    .locator(".aapv-message--assistant")
    .nth(assistantCount);
  await expect(assistant).toBeVisible({ timeout: 90_000 });

  const workflowTrail = assistant.locator(".aapv-workflow-trail");
  await expect(workflowTrail).toBeVisible({ timeout: 10_000 });
  await expect
    .poll(
      async () => workflowTrail.locator(".aapv-workflow-trail__item").count(),
      {
        message: "workflow trail renders while the turn is running",
        timeout: 10_000,
      },
    )
    .toBeGreaterThan(0);
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
  expectPublicWidgetSafe(
    await frame
      .locator("body")
      .evaluate(() => document.documentElement.innerHTML),
  );

  await expect
    .poll(async () => (await assistant.textContent())?.trim().length || 0, {
      message: "assistant response becomes non-empty",
      timeout: 90_000,
    })
    .toBeGreaterThan(0);
  await expect
    .poll(async () => assistant.locator(".aapv-product-card").count(), {
      message: "assistant renders catalog-backed recommendation cards",
      timeout: 90_000,
    })
    .toBeGreaterThan(0);
  await expect(frame.locator("#aapv-message-input")).toBeEnabled({
    timeout: 90_000,
  });
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
  await page.waitForTimeout(2_000);
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
  await expect(frame.locator("#aapv-message-input")).toBeEnabled();

  const retryObserved = await frame
    .locator("body")
    .getAttribute("data-aapv-live-retry-observed");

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
          .filter((key): key is string => Boolean(key))
          .filter((key) => key.startsWith(prefix))
          .map((key) => window.localStorage.getItem(key))
          .find((value) => value?.startsWith("chat_sess_")) || null
      );
    }, TENANT_PUBLIC_ID);

  expect(
    retryObserved,
    "retry CTA was never rendered during the successful cycle",
  ).toBe("false");
  expect(
    sessionId,
    "widget session id is available for safe backend correlation",
  ).toMatch(/^chat_sess_/);
  expect(statuses.config).toContain(200);
  expect(statuses.sessionCreate).toEqual([201]);
  expect(statuses.turnStream).toEqual([200]);
  expect(diagnostics.consoleErrors).toEqual([]);
  expect(diagnostics.pageErrors).toEqual([]);
  expect(diagnostics.requestFailures).toEqual([]);

  console.log(
    `widget_live_qa ${JSON.stringify({
      tenantPublicId: TENANT_PUBLIC_ID,
      sessionId,
      workflowTrailObserved: true,
      retryObserved: false,
      requestStatuses: statuses,
      consoleErrorCount: diagnostics.consoleErrors.length,
      pageErrorCount: diagnostics.pageErrors.length,
      requestFailureCount: diagnostics.requestFailures.length,
    })}`,
  );
});
