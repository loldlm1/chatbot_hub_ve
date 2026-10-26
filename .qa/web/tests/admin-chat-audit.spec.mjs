import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const TENANT_ID = process.env.CHAT_AUDIT_TENANT_ID;
const SESSION_ID = process.env.CHAT_AUDIT_SESSION_ID;
const TURN_ID = process.env.CHAT_AUDIT_TURN_ID;

test("admin chat workspaces render sanitized context and safe evidence", async ({ page }) => {
  test.skip(!TENANT_ID || !SESSION_ID || !TURN_ID, "chat audit identifiers are required");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill("qa-admin@example.test");
  await page.getByLabel("Password").fill("valid-password-123");
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}/conversations/${SESSION_ID}`, {
    waitUntil: "domcontentloaded"
  });
  await expect(page.getByRole("heading", { name: "Session workspace" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Retained conversation context" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Memory and runtime summary" })).toBeVisible();
  await expect(page.getByText("Full transcript export")).toBeVisible();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}/turns/${TURN_ID}`, {
    waitUntil: "domcontentloaded"
  });
  await expect(page.getByRole("heading", { name: "Turn workspace" })).toBeVisible();
  await expect(page.getByText("Prompt, workflow, and structured evidence")).toBeVisible();
  await expect(page.getByText("Linked sanitized context")).toBeVisible();
  await expect(page.getByText("Raw safe turn metadata")).toBeVisible();
});
