import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";
const TENANT_ID = process.env.CHAT_AUDIT_TENANT_ID;
const SESSION_ID = process.env.CHAT_AUDIT_SESSION_ID;
const TURN_ID = process.env.CHAT_AUDIT_TURN_ID;

test("admin chat audit renders sanitized transcript and exact manifests", async ({ page }) => {
  test.skip(!TENANT_ID || !SESSION_ID || !TURN_ID, "chat audit identifiers are required");

  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill("qa-admin@example.test");
  await page.getByLabel("Password").fill("valid-password-123");
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}/chat-sessions/${SESSION_ID}`, {
    waitUntil: "domcontentloaded"
  });
  await expect(page.getByRole("heading", { name: "Stored sanitized transcript" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "AgentMemory context" })).toBeVisible();
  await expect(page.getByRole("heading", { name: "AgentMemory summaries" })).toBeVisible();

  await page.goto(`${BASE_URL}/admin/tenants/${TENANT_ID}/chat-turns/${TURN_ID}`, {
    waitUntil: "domcontentloaded"
  });
  await expect(page.getByText("Exact safe prompt manifests")).toBeVisible();
  await expect(page.getByText("Linked sanitized context")).toBeVisible();
});
