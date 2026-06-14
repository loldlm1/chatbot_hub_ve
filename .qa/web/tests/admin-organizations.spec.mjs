import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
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

  const membershipForm = page.locator('form[phx-submit="add_tenant"]');
  await membershipForm.getByLabel("Tenant").selectOption(TENANT_ID);
  await membershipForm.getByLabel("Relationship").selectOption("managed");
  await membershipForm.getByLabel("Order").fill("1");
  await membershipForm.getByRole("button", { name: "Save" }).click();

  await expect(page.getByText(TENANT_NAME, { exact: true })).toBeVisible();
  await expect(page.getByRole("cell", { name: "managed" })).toBeVisible();

  const originForm = page.locator('form[phx-submit="add_origin"]');
  await originForm.getByLabel("Origin").fill("https://phase54-mall.example.test");
  await originForm.getByRole("button", { name: "Add" }).click();

  await expect(page.getByText("https://phase54-mall.example.test")).toBeVisible();
  await expect(page.getByText("integration credentials")).toBeVisible();

  await expect(page.getByRole("heading", { name: "Organization widget tokens" })).toBeVisible();
  const tokenForm = page.locator('form[phx-submit="create_widget_key"]');
  await tokenForm.getByLabel("Token name").fill(`Phase 54 Browser Token ${Date.now()}`);
  await tokenForm.getByRole("button", { name: "Create token" }).click();
  await expect(page.locator('[data-test-id="organization-widget-token"]')).toContainText(
    "aap_org_wgt_"
  );
  await expect(page.locator("body")).not.toContainText("chv_");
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
