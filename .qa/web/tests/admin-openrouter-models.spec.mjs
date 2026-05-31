import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const ADMIN_EMAIL = process.env.ADMIN_EMAIL || "qa-admin@example.test";
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || "valid-password-123";
const FAILED_MODEL_ID = process.env.QA_FAILED_MODEL_ID || "qa/failed-sprint5";
const DISABLED_MODEL_ID = process.env.QA_DISABLED_MODEL_ID || "qa/disabled-sprint5";

async function signIn(page) {
  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
}

async function openModels(page) {
  await page.goto(`${BASE_URL}/admin/openrouter-models`, { waitUntil: "domcontentloaded" });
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

test("admin OpenRouter models page exposes add, filters, retry, disabled, and order controls", async ({
  page
}) => {
  await page.setViewportSize({ width: 1366, height: 900 });
  await signIn(page);
  await openModels(page);

  await expect(page.getByRole("heading", { name: "OpenRouter models" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Add model" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Global default route order" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Catalog state" })).toBeVisible();

  const modelId = `qa/browser-${Date.now()}`;
  await page.getByLabel("Model id").fill(modelId);
  await page.getByLabel("Label").fill("Browser QA Model");
  await page.getByRole("button", { name: "Add" }).click();
  await expect(page.getByText("Model queued for validation.")).toBeVisible();
  await expect(page.getByText(`openrouter/${modelId}`)).toBeVisible();

  await page.getByRole("link", { name: "Failed" }).click();
  const failedRow = page.locator("tr", { hasText: FAILED_MODEL_ID });
  await expect(failedRow).toBeVisible();
  await expect(failedRow.getByRole("button", { name: "Retry" })).toBeVisible();

  await page.getByRole("link", { name: "Disabled" }).click();
  await expect(page.getByText(DISABLED_MODEL_ID)).toBeVisible();

  await page.getByRole("link", { name: "Validated" }).click();
  await expect(page.locator("#global-openrouter-order")).toBeVisible();
  await expect(page.getByText("Provider ranking").first()).toBeVisible();
  await expect(page.locator('button[aria-label^="Move"]').first()).toBeVisible();
  await expectNoDocumentOverflow(page);

  await page.setViewportSize({ width: 375, height: 667 });
  await openModels(page);
  await expect(page.getByRole("heading", { name: "Add model" })).toBeVisible();
  await expect(page.getByRole("link", { name: "Failed" })).toBeVisible();
  await expect(page.locator("#global-openrouter-order")).toBeVisible();
  await expectNoDocumentOverflow(page);
});
