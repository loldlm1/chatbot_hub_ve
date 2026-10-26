import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const TENANT_ID = process.env.ADMIN_TENANT_ID;
const ADMIN_EMAIL = process.env.ADMIN_EMAIL || "qa-admin@example.test";
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || "valid-password-123";

async function signInAndOpenTenant(page) {
  test.skip(!TENANT_ID, "ADMIN_TENANT_ID is required");
  test.skip(!ADMIN_EMAIL, "ADMIN_EMAIL is required");
  test.skip(!ADMIN_PASSWORD, "ADMIN_PASSWORD is required");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}/settings#llm-routing`, {
    waitUntil: "domcontentloaded"
  });
  await page.waitForFunction(() => window.liveSocket?.isConnected?.(), null, { timeout: 15_000 });
}

async function expectControlWithinViewport(locator) {
  const box = await locator.boundingBox();
  expect(box).toBeTruthy();
  expect(box.width).toBeGreaterThan(0);
  expect(box.x).toBeGreaterThanOrEqual(0);
}

test("admin tenant settings splits widget experience and LLM routing forms", async ({ page }) => {
  await signInAndOpenTenant(page);

  await expect(page.getByRole("heading", { name: "Widget experience" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "LLM routing" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Save widget experience" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Save LLM routing" })).toBeVisible();
  await expect(page.getByText("OpenRouter fallback models")).toHaveCount(0);
  await expect(page.locator('textarea[name="widget[openrouter_model_fallbacks]"]')).toHaveCount(0);
  await expect(page.getByText("Native tool rounds")).toHaveCount(0);
  await expect(page.locator('[name="widget[max_native_tool_rounds]"]')).toHaveCount(0);
  await expect(page.getByText("Planner attempts")).toBeVisible();
  await expect(page.getByText("3 fixed")).toBeVisible();
  await expect(page.getByText("Tool retries")).toBeVisible();
  await expect(page.getByText("Evidence-gated")).toBeVisible();
  await expect(page.getByText("Daily live attempt cap")).toBeVisible();
  await expect(page.getByText("One shopper message can consume multiple LLM attempts")).toBeVisible();
  await expect(
    page.getByText("paid routes may also be governed by daily cost budgets")
  ).toBeVisible();

  const routeTextarea = page.locator('textarea[name="widget[live_llm_routes]"]');
  await expect(routeTextarea).toBeVisible();
  await expect(routeTextarea).toHaveValue(/openrouter\//);
  await expectControlWithinViewport(routeTextarea);
  await expectControlWithinViewport(page.getByRole("button", { name: "Save LLM routing" }));
});

test("admin LLM routing form shows route validation errors without losing textarea text", async ({
  page
}) => {
  await signInAndOpenTenant(page);

  const routeTextarea = page.locator('textarea[name="widget[live_llm_routes]"]');
  const submittedRoutes = "missing/provider-model\nopenrouter/deepseek/deepseek-v4-flash";

  await routeTextarea.fill(submittedRoutes);
  await page.getByRole("button", { name: "Save LLM routing" }).click();

  await expect(page.getByText("has an invalid entry")).toBeVisible();
  await expect(routeTextarea).toHaveValue(submittedRoutes);
});
