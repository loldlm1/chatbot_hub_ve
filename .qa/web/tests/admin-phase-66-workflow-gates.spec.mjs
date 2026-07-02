import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const ADMIN_EMAIL = process.env.PHASE66_ADMIN_EMAIL;
const ADMIN_PASSWORD = process.env.PHASE66_ADMIN_PASSWORD;
const TENANT_ID = process.env.PHASE66_TENANT_ID;
const TENANT_WORKFLOW_ID = process.env.PHASE66_TENANT_WORKFLOW_ID;
const TENANT_PASSING_VERSION_ID = process.env.PHASE66_TENANT_PASSING_VERSION_ID;
const TENANT_MISSING_VERSION_ID = process.env.PHASE66_TENANT_MISSING_VERSION_ID;
const TENANT_FAILED_VERSION_ID = process.env.PHASE66_TENANT_FAILED_VERSION_ID;
const ORGANIZATION_ID = process.env.PHASE66_ORGANIZATION_ID;
const ORGANIZATION_WORKFLOW_ID = process.env.PHASE66_ORGANIZATION_WORKFLOW_ID;
const ORGANIZATION_VERSION_ID = process.env.PHASE66_ORGANIZATION_VERSION_ID;

const requiredFixture = [
  ADMIN_EMAIL,
  ADMIN_PASSWORD,
  TENANT_ID,
  TENANT_WORKFLOW_ID,
  TENANT_PASSING_VERSION_ID,
  TENANT_MISSING_VERSION_ID,
  TENANT_FAILED_VERSION_ID,
  ORGANIZATION_ID,
  ORGANIZATION_WORKFLOW_ID,
  ORGANIZATION_VERSION_ID
];

const forbiddenStrings = [
  "raw_prompt",
  "provider_response",
  "provider_request",
  "hidden_reasoning",
  "reasoning_details",
  "tool_result",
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
  test.skip(requiredFixture.some((value) => !value), "run the local Phase 66 fixture runner");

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

async function expectNoUnsafeText(page) {
  const text = await page.locator("body").innerText();

  for (const forbidden of forbiddenStrings) {
    expect(text).not.toContain(forbidden);
  }
}

async function openTenantVersion(page, versionId) {
  await page.goto(
    `${BASE_URL}/admin/tenants/${TENANT_ID}/workflows?workflow=${TENANT_WORKFLOW_ID}&version=${versionId}`,
    { waitUntil: "domcontentloaded" }
  );
  await waitForLiveView(page);
}

test("admin workflow builder eval gates and kill switch are browser-safe", async ({ page }) => {
  const diagnostics = captureDiagnostics(page);
  await signIn(page);

  await openTenantVersion(page, TENANT_MISSING_VERSION_ID);
  const missingGate = page.locator("[data-eval-gate-panel]");
  await expect(missingGate).toContainText("Required deterministic eval");
  await expect(missingGate).toContainText("No eval run");
  await expect(missingGate).toContainText("missing_eval");
  await expect(page.locator("[data-confirm-activation]")).toBeDisabled();

  await openTenantVersion(page, TENANT_FAILED_VERSION_ID);
  const failedGate = page.locator("[data-eval-gate-panel]");
  await expect(failedGate.locator("[data-gate-blocking-reasons]")).toContainText(
    "required_eval_failed"
  );
  await expect(page.locator("[data-confirm-activation]")).toBeDisabled();

  await openTenantVersion(page, TENANT_PASSING_VERSION_ID);
  const passingGate = page.locator("[data-eval-gate-panel]");
  const killSwitch = page.locator("[data-kill-switch-panel]");
  await expect(passingGate).toContainText("workflow_eval.planned_tool_answer.required_v1");
  await expect(killSwitch).toContainText("default_scope");

  await passingGate.locator("[data-run-required-eval]").click();
  await expect(page.locator("body")).toContainText("Required eval passed.");
  await expect(passingGate).toContainText("passed");
  await expect(page.locator("[data-confirm-activation]")).toBeEnabled();

  await page.locator("[data-confirm-activation]").click();
  await expect(page.locator("[data-assignment-confirmation]")).toContainText("Confirm activation");
  await page.locator("[data-cancel-assignment-action]").click();

  await killSwitch.locator("[data-confirm-set-kill-switch]").click();
  await expect(page.locator("[data-kill-switch-confirmation]")).toContainText(
    "Confirm kill switch"
  );
  await page.locator("[data-set-kill-switch]").click();
  await expect(page.locator("body")).toContainText("Activation kill switch set.");
  await expect(killSwitch).toContainText("disabled_by_kill_switch");
  await expect(page.locator("[data-confirm-activation]")).toBeDisabled();

  await killSwitch.locator("[data-confirm-clear-kill-switch]").click();
  await page.locator("[data-clear-kill-switch]").click();
  await expect(page.locator("body")).toContainText("Activation kill switch cleared.");
  await expect(killSwitch).toContainText("default_scope");

  await page.goto(
    `${BASE_URL}/admin/organizations/${ORGANIZATION_ID}/workflows?workflow=${ORGANIZATION_WORKFLOW_ID}&version=${ORGANIZATION_VERSION_ID}`,
    { waitUntil: "domcontentloaded" }
  );
  await waitForLiveView(page);
  await expect(page.locator("[data-eval-gate-panel]")).toContainText("Required deterministic eval");
  await expect(page.locator("[data-kill-switch-panel]")).toContainText("Activation kill switch");

  await expectNoUnsafeText(page);
  await expectElementWithinViewport(page, page.locator("[data-eval-gate-panel]"));
  await expectElementWithinViewport(page, page.locator("[data-kill-switch-panel]"));
  await expectNoDocumentOverflow(page);

  expect(diagnostics.consoleErrors).toEqual([]);
  expect(diagnostics.pageErrors).toEqual([]);
  expect(diagnostics.requestFailures).toEqual([]);
  expect(diagnostics.badResponses).toEqual([]);
});
