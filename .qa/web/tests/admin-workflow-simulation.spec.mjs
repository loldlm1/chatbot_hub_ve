import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const ADMIN_EMAIL = process.env.PHASE65_ADMIN_EMAIL;
const ADMIN_PASSWORD = process.env.PHASE65_ADMIN_PASSWORD;
const TENANT_ID = process.env.PHASE65_TENANT_ID;
const TENANT_WORKFLOW_ID = process.env.PHASE65_TENANT_WORKFLOW_ID;
const TENANT_VERSION_ID = process.env.PHASE65_TENANT_VERSION_ID;
const TENANT_WORKFLOW_NAME = process.env.PHASE65_TENANT_WORKFLOW_NAME;
const ORGANIZATION_ID = process.env.PHASE65_ORGANIZATION_ID;
const ORGANIZATION_WORKFLOW_ID = process.env.PHASE65_ORGANIZATION_WORKFLOW_ID;
const ORGANIZATION_VERSION_ID = process.env.PHASE65_ORGANIZATION_VERSION_ID;

const requiredFixture = [
  ADMIN_EMAIL,
  ADMIN_PASSWORD,
  TENANT_ID,
  TENANT_WORKFLOW_ID,
  TENANT_VERSION_ID,
  TENANT_WORKFLOW_NAME,
  ORGANIZATION_ID,
  ORGANIZATION_WORKFLOW_ID,
  ORGANIZATION_VERSION_ID
];

const forbiddenStrings = [
  "raw_prompt",
  "provider_response",
  "tool_result",
  "aapv_int_",
  "aapv_adm_",
  "Bearer "
];

async function signIn(page) {
  test.skip(requiredFixture.some((value) => !value), "run the local Phase 65 fixture runner");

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

test("admin workflow builder simulates and replays tenant and organization workflow versions", async ({
  page
}) => {
  await signIn(page);

  await page.goto(
    `${BASE_URL}/admin/tenants/${TENANT_ID}/workflows?workflow=${TENANT_WORKFLOW_ID}&version=${TENANT_VERSION_ID}`,
    { waitUntil: "domcontentloaded" }
  );
  await waitForLiveView(page);

  const tenantPanel = page.locator("[data-workflow-simulation]");
  await expect(page.getByRole("heading", { name: "Agentic workflows" })).toBeVisible();
  await expect(tenantPanel).toContainText("Simulation playground");
  await expect(tenantPanel.getByLabel("Scenario")).toBeVisible();

  await tenantPanel.getByLabel("Scenario").selectOption("fast_answer");
  await tenantPanel.getByRole("button", { name: "Run simulation" }).click();

  await expect(tenantPanel.locator("[data-simulation-graph-overlay]")).toContainText(
    "planner_initial -> respond_fast_path"
  );
  await expect(tenantPanel.locator("[data-simulation-trace]")).toContainText("Node enter");
  await expect(tenantPanel.getByRole("button", { name: "Replay latest simulation" })).toBeEnabled();

  await tenantPanel.getByRole("button", { name: "Replay latest simulation" }).click();
  await expect(tenantPanel.locator("[data-simulation-step-audit]")).toContainText(
    "Trace replay step audit"
  );
  await expect(tenantPanel.locator("[data-simulation-step-audit]")).toContainText(
    "planner_initial"
  );
  await expect(tenantPanel.locator("[data-simulation-step-audit]")).toContainText(
    "edge.planner_initial.fast_response"
  );

  await tenantPanel.getByLabel("Scenario").selectOption("tool_assessment_success");
  await tenantPanel.getByRole("button", { name: "Run simulation" }).click();
  await expect(tenantPanel.locator("[data-simulation-compact-loop]")).toContainText(
    "Tool rounds"
  );
  await expect(tenantPanel).toContainText("Tool authorization");
  await expect(tenantPanel).toContainText("grant.storefront_catalog_read_only");
  await expectNoUnsafeText(page);

  await page.setViewportSize({ width: 375, height: 667 });
  await expectElementWithinViewport(page, tenantPanel);

  await page.setViewportSize({ width: 1366, height: 900 });
  await page.goto(
    `${BASE_URL}/admin/organizations/${ORGANIZATION_ID}/workflows?workflow=${ORGANIZATION_WORKFLOW_ID}&version=${ORGANIZATION_VERSION_ID}`,
    { waitUntil: "domcontentloaded" }
  );
  await waitForLiveView(page);

  const organizationPanel = page.locator("[data-workflow-simulation]");
  await expect(organizationPanel).toContainText("Simulation playground");
  await expect(page.locator("body")).not.toContainText(TENANT_WORKFLOW_NAME);

  await organizationPanel.getByLabel("Scenario").selectOption("fast_answer");
  await organizationPanel.getByRole("button", { name: "Run simulation" }).click();
  await expect(organizationPanel.locator("[data-simulation-graph-overlay]")).toContainText(
    "respond"
  );
  await expectNoUnsafeText(page);
  await expectNoDocumentOverflow(page);
});
