import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const ADMIN_EMAIL = process.env.PHASE68_ADMIN_EMAIL;
const ADMIN_PASSWORD = process.env.PHASE68_ADMIN_PASSWORD;
const TENANT_ID = process.env.PHASE68_TENANT_ID;
const TENANT_WORKFLOW_ID = process.env.PHASE68_TENANT_WORKFLOW_ID;
const TENANT_VERSION_ID = process.env.PHASE68_TENANT_VERSION_ID;
const TENANT_ASSIGNMENT_ID = process.env.PHASE68_TENANT_ASSIGNMENT_ID;
const TENANT_LIVE_EVAL_ID = process.env.PHASE68_TENANT_LIVE_EVAL_ID;

const requiredFixture = [
  ADMIN_EMAIL,
  ADMIN_PASSWORD,
  TENANT_ID,
  TENANT_WORKFLOW_ID,
  TENANT_VERSION_ID,
  TENANT_ASSIGNMENT_ID,
  TENANT_LIVE_EVAL_ID
];

const forbiddenStrings = [
  "raw_prompt",
  "provider_response",
  "provider_request",
  "hidden_reasoning",
  "reasoning_details",
  "tool_result",
  "token_digest",
  "authorization_header",
  "Authorization:",
  "aapv_int_",
  "aapv_adm_",
  "Bearer "
];

function safeDiagnostic(value) {
  return String(value)
    .replace(/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/g, "[redacted-token]")
    .replace(/Bearer\s+\S+/gi, "Bearer [redacted]")
    .slice(0, 240);
}

function captureDiagnostics(page) {
  const diagnostics = {
    consoleErrors: [],
    pageErrors: [],
    requestFailures: [],
    badResponses: []
  };

  page.on("console", (message) => {
    if (message.type() === "error") diagnostics.consoleErrors.push(safeDiagnostic(message.text()));
  });

  page.on("pageerror", (error) => {
    diagnostics.pageErrors.push(safeDiagnostic(error.message));
  });

  page.on("requestfailed", (request) => {
    diagnostics.requestFailures.push(
      `${request.method()} ${new URL(request.url()).pathname} ${safeDiagnostic(
        request.failure()?.errorText || "request_failed"
      )}`
    );
  });

  page.on("response", (response) => {
    const url = new URL(response.url());
    const status = response.status();

    if (url.origin === new URL(BASE_URL).origin && status >= 400 && !url.pathname.endsWith("/favicon.ico")) {
      diagnostics.badResponses.push(`${status} ${url.pathname}`);
    }
  });

  return diagnostics;
}

async function signIn(page) {
  test.skip(requiredFixture.some((value) => !value), "run the local Phase 68 fixture runner");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/admin$/);
}

async function waitForLiveView(page) {
  await page.waitForFunction(() => window.liveSocket?.isConnected?.(), null, {
    timeout: 15_000
  });
}

async function expectNoUnsafePanelText(panel) {
  const text = await panel.innerText();

  for (const forbidden of forbiddenStrings) {
    expect(text).not.toContain(forbidden);
  }
}

async function expectNoDocumentOverflow(page) {
  const size = await page.evaluate(() => ({
    width: document.documentElement.clientWidth,
    scrollWidth: document.documentElement.scrollWidth
  }));

  expect(size.scrollWidth).toBeLessThanOrEqual(size.width + 2);
}

async function expectElementWithinViewport(page, locator) {
  await locator.scrollIntoViewIfNeeded();

  const [box, viewport, scrollWidth] = await Promise.all([
    locator.boundingBox(),
    page.viewportSize(),
    locator.evaluate((element) => element.scrollWidth)
  ]);

  expect(box).toBeTruthy();
  expect(box.x).toBeGreaterThanOrEqual(0);
  expect(box.x + box.width).toBeLessThanOrEqual(viewport.width + 2);
  expect(scrollWidth).toBeLessThanOrEqual(Math.ceil(box.width) + 2);
}

test("tenant workflow builder renders phase 68 canary readiness safely", async ({ page }) => {
  const diagnostics = captureDiagnostics(page);
  await signIn(page);

  await page.goto(
    `${BASE_URL}/admin/tenants/${TENANT_ID}/workflows?workflow=${TENANT_WORKFLOW_ID}&version=${TENANT_VERSION_ID}`,
    { waitUntil: "domcontentloaded" }
  );
  await waitForLiveView(page);

  const panel = page.locator("[data-canary-readiness]");
  await expect(panel).toBeVisible();
  await expect(panel).toContainText("Canary readiness");
  await expect(panel).toContainText("Assignment-backed staging canary");
  await expect(panel).toContainText("static_default");
  await expect(panel).toContainText("staging · assignment_canary");
  await expect(panel).toContainText(TENANT_VERSION_ID);
  await expect(panel).toContainText(TENANT_ASSIGNMENT_ID);
  await expect(panel).toContainText(TENANT_LIVE_EVAL_ID);
  await expect(panel).toContainText("passed");
  await expect(panel).toContainText("1/10 turns");
  await expect(panel).toContainText("hold");
  await expect(panel).toContainText("insufficient_canary_sample");

  await expectNoUnsafePanelText(panel);
  await expectElementWithinViewport(page, panel);
  await expectNoDocumentOverflow(page);

  expect(diagnostics.consoleErrors).toEqual([]);
  expect(diagnostics.pageErrors).toEqual([]);
  expect(diagnostics.requestFailures).toEqual([]);
  expect(diagnostics.badResponses).toEqual([]);
});
