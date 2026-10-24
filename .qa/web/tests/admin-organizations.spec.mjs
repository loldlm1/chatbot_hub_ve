import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "https://localhost:4443";
const ADMIN_EMAIL = process.env.PHASE54_ADMIN_EMAIL || "phase54-owner@example.test";
const ADMIN_PASSWORD = process.env.PHASE54_ADMIN_PASSWORD || "phase54-valid-password";
const TENANT_ID = process.env.PHASE54_TENANT_ID;
const TENANT_NAME = process.env.PHASE54_TENANT_NAME || "Phase 54 Store";

async function signIn(page) {
  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
}

async function openOrganizations(page) {
  await page.goto(`${BASE_URL}/admin/organizations`, { waitUntil: "domcontentloaded" });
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

test("admin organizations page creates an organization and manages its scope", async ({ page }) => {
  test.skip(!TENANT_ID, "PHASE54_TENANT_ID is required");

  await page.setViewportSize({ width: 1366, height: 900 });
  await signIn(page);
  await openOrganizations(page);

  await expect(page.getByRole("heading", { name: "Organizations" })).toBeVisible();
  await expect(page.getByText("Scope discipline")).toBeVisible();
  await expect(page.getByRole("link", { name: "Organizations", exact: true })).toHaveAttribute(
    "aria-current",
    "page"
  );

  const organizationName = `Phase 54 Browser Mall ${Date.now()}`;
  const createForm = page.locator('form[phx-submit="create_organization"]');
  await createForm.getByLabel("Name").fill(organizationName);
  await createForm.getByLabel("Kind").selectOption("mall");
  await createForm.getByLabel("Status").selectOption("active");
  await createForm.getByRole("button", { name: "Create" }).click();

  await expect(page).toHaveURL(/\/admin\/organizations\/\d+$/);
  await expect(page.getByRole("heading", { name: organizationName })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Tenant memberships" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Allowed origins" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Organization assistant" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Knowledge scope tenants" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Organization RAG readiness" })).toBeVisible();

  const membershipForm = page.locator('form[phx-submit="add_tenant"]');
  await membershipForm.getByLabel("Tenant").selectOption(TENANT_ID);
  await membershipForm.getByLabel("Relationship").selectOption("managed");
  await membershipForm.getByLabel("Order").fill("1");
  await membershipForm.getByRole("button", { name: "Save" }).click();

  await expect(
    page.locator(".admin-table-region table").first().getByText(TENANT_NAME, { exact: true })
  ).toBeVisible();
  await expect(page.getByRole("cell", { name: "managed" })).toBeVisible();

  const scopeForm = page.locator('form[phx-submit="add_scope_tenant"]');
  await scopeForm.getByLabel("Tenant").selectOption(TENANT_ID);
  await scopeForm.getByLabel("Priority").fill("2");
  await scopeForm.getByRole("button", { name: "Add" }).click();

  await expect(page.getByText("Knowledge scope tenant saved.")).toBeVisible();
  await expect(page.getByRole("heading", { name: "Organization RAG readiness" })).toBeVisible();

  const originForm = page.locator('form[phx-submit="add_origin"]');
  await originForm.getByLabel("Origin").fill("https://phase54-mall.example.test");
  await originForm.getByRole("button", { name: "Add" }).click();

  await expect(page.getByText("https://phase54-mall.example.test")).toBeVisible();
  await expect(page.getByText("integration credentials")).toBeVisible();

  await expect(page.getByRole("heading", { name: "Organization widget tokens" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Install diagnostics" })).toBeVisible();
  const tokenForm = page.locator('form[phx-submit="create_widget_key"]');
  await tokenForm.getByLabel("Token name").fill(`Phase 54 Browser Token ${Date.now()}`);
  await tokenForm.getByRole("button", { name: "Create token" }).click();
  const tokenLocator = page.locator('[data-test-id="organization-widget-token"]');
  await expect(tokenLocator).toContainText("aap_org_wgt_");
  const rawToken = (await tokenLocator.innerText()).trim();

  const diagnosticForm = page.locator('form[phx-submit="diagnose_widget"]');
  await diagnosticForm.getByLabel("Origin").fill("https://phase54-mall.example.test");
  await diagnosticForm.getByLabel("Organization widget token").fill(rawToken);
  await diagnosticForm.getByRole("button", { name: "Run diagnostics" }).click();

  const diagnostics = page.locator('[data-test-id="organization-widget-diagnostics"]');
  await expect(diagnostics).toContainText("Diagnostic result");
  await expect(diagnostics).toContainText("Token is active");
  await expect(diagnostics).toContainText("Widget is enabled");
  await expect(diagnostics).not.toContainText(rawToken);
  await expect(page.locator("body")).not.toContainText("aapv_");
  await expectNoDocumentOverflow(page);

  await page.setViewportSize({ width: 375, height: 667 });
  await page.reload({ waitUntil: "domcontentloaded" });
  await page.waitForFunction(() => window.liveSocket?.isConnected?.(), null, {
    timeout: 15_000
  });

  await page.locator("details.admin-mobile-menu > summary").click();
  await expect(page.locator('[data-admin-nav="mobile"]')).toBeVisible();
  await expect(page.locator('[data-admin-nav="mobile"]').getByRole("link", {
    name: "Organizations",
    exact: true
  })).toHaveAttribute("aria-current", "page");
  await expectNoDocumentOverflow(page);
});
