import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const TENANT_ID = process.env.ATTEMPT_AUDIT_TENANT_ID;
const ATTEMPT_ID = process.env.ATTEMPT_AUDIT_ATTEMPT_ID;
const ADMIN_EMAIL = process.env.ADMIN_EMAIL || "qa-admin@example.test";
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || "valid-password-123";
const EXPECTED_TEXTS = (
  process.env.ATTEMPT_AUDIT_EXPECTED_TEXTS || "deepinfra/bf16,[EMAIL],gen_browser_qa"
)
  .split(",")
  .map((text) => text.trim())
  .filter(Boolean);
const EXPECTED_PROMPT_LAYER_TEXTS = (
  process.env.ATTEMPT_AUDIT_EXPECTED_PROMPT_LAYER_TEXTS ||
  "planner_review_policy,<evidence_review_policy>"
)
  .split(",")
  .map((text) => text.trim())
  .filter(Boolean);

test("admin attempt audit renders sanitized provider I/O", async ({ page }) => {
  test.skip(!TENANT_ID || !ATTEMPT_ID, "attempt audit identifiers are required");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}/llm-attempts/${ATTEMPT_ID}`, {
    waitUntil: "domcontentloaded"
  });

  await expect(page.getByRole("heading", { name: "LLM attempt audit" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Provider request JSON" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Provider output JSON" })).toBeVisible();
  for (const expectedText of EXPECTED_TEXTS) {
    await expect(page.getByText(expectedText).first()).toBeVisible();
  }
  await expect(
    page.getByRole("heading", { name: "Prompt manifest and structured audits" })
  ).toBeVisible();
  for (const expectedLayerText of EXPECTED_PROMPT_LAYER_TEXTS) {
    await expect(page.getByText(expectedLayerText).first()).toBeVisible();
  }
  await expect(page.getByText("XML").first()).toBeVisible();
  await expect(page.getByText("JSON").first()).toBeVisible();
  await expect(
    page.getByRole("button", { name: /Copy system prompt content/i }).first()
  ).toBeVisible();
});
