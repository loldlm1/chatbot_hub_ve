import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const TENANT_ID = process.env.ATTEMPT_AUDIT_TENANT_ID;
const ATTEMPT_ID = process.env.ATTEMPT_AUDIT_ATTEMPT_ID;

test("admin attempt audit renders sanitized provider I/O", async ({ page }) => {
  test.skip(!TENANT_ID || !ATTEMPT_ID, "attempt audit identifiers are required");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill("qa-admin@example.test");
  await page.getByLabel("Password").fill("valid-password-123");
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}/llm-attempts/${ATTEMPT_ID}`, {
    waitUntil: "domcontentloaded"
  });

  await expect(page.getByRole("heading", { name: "LLM attempt audit" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Provider request JSON" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Provider output JSON" })).toBeVisible();
  await expect(page.getByText("deepinfra/bf16").first()).toBeVisible();
  await expect(page.getByText("[EMAIL]").first()).toBeVisible();
  await expect(page.getByText("gen_browser_qa").first()).toBeVisible();
  await expect(
    page.getByRole("heading", { name: "Prompt manifest and structured audits" })
  ).toBeVisible();
  await expect(page.getByText("planner_review_policy").first()).toBeVisible();
  await expect(page.getByText("<evidence_review_policy>").first()).toBeVisible();
  await expect(page.getByText("XML").first()).toBeVisible();
  await expect(page.getByText("JSON").first()).toBeVisible();
  await expect(
    page.getByRole("button", { name: /Copy system prompt content/i }).first()
  ).toBeVisible();
});
