import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const TENANT_ID = process.env.ATTEMPT_AUDIT_TENANT_ID;
const ATTEMPT_ID = process.env.ATTEMPT_AUDIT_ATTEMPT_ID;
const ADMIN_EMAIL = process.env.ADMIN_EMAIL || "qa-admin@example.test";
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || "valid-password-123";
const EXPECTED_TEXTS = (
  process.env.ATTEMPT_AUDIT_EXPECTED_TEXTS || "[EMAIL],gen_browser_qa"
)
  .split(",")
  .map((text) => text.trim())
  .filter(Boolean);
const EXPECTED_PROMPT_LAYER_TEXTS = (
  process.env.ATTEMPT_AUDIT_EXPECTED_PROMPT_LAYER_TEXTS ||
  "planner_review_policy,content_sha256,sha="
)
  .split(",")
  .map((text) => text.trim())
  .filter(Boolean);

test("admin attempt inspector renders safe structures", async ({ page }) => {
  test.skip(!TENANT_ID || !ATTEMPT_ID, "attempt audit identifiers are required");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}/attempts/${ATTEMPT_ID}`, {
    waitUntil: "domcontentloaded"
  });

  await expect(page.getByRole("heading", { name: "LLM attempt inspector" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Outcome, route, retry, and timing" })).toBeVisible();
  await expect(page.getByText("Safe request structure")).toBeVisible();
  await expect(page.getByText("Safe response structure")).toBeVisible();
  await expect(page.getByText("Raw safe metadata")).toBeVisible();
  await expect(page.getByRole("heading", { name: "Provider request JSON" })).toHaveCount(0);
  await expect(page.getByRole("heading", { name: "Provider output JSON" })).toHaveCount(0);
  for (const expectedText of EXPECTED_TEXTS) {
    await expect(page.getByText(expectedText).first()).toBeVisible();
  }
  await expect(
    page.getByRole("heading", { name: "Prompt references and structured evidence" })
  ).toBeVisible();
  for (const expectedLayerText of EXPECTED_PROMPT_LAYER_TEXTS) {
    await expect(page.getByText(expectedLayerText).first()).toBeVisible();
  }
  await expect(page.getByText("XML").first()).toBeVisible();
  await expect(page.getByText("JSON").first()).toBeVisible();
  await expect(
    page.getByRole("button", { name: /Copy system prompt metadata/i }).first()
  ).toBeVisible();
});
