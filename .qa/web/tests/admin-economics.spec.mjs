import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://127.0.0.1:4000";

test("admin economics calculator renders the scenario workspace", async ({ page }) => {
  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill("qa-admin@example.test");
  await page.getByLabel("Password").fill("valid-password-123");
  await page.getByRole("button", { name: "Sign in" }).click();

  await page.goto(`${BASE_URL}/admin/economics`, { waitUntil: "domcontentloaded" });
  await expect(page.getByRole("heading", { name: "Economics calculator" })).toBeVisible();
  await expect(page.getByText("Calculator workspace")).toBeVisible();
  await expect(page.getByLabel("Margin benefit %")).toBeVisible();
  await expect(page.getByLabel("Input price / 1M tokens")).toHaveValue(/\d+\.\d{5}/);
  await expect(page.getByLabel("Starter price")).toHaveValue("150.00");
  await expect(page.getByText("Scenario estimate / turn")).toBeVisible();
  await expect(page.getByText("Provider actual / turn")).toBeVisible();
  await expect(page.getByText("Historical audit / turn")).toBeVisible();
  await expect(page.getByText("Saved scenarios")).toBeVisible();
  await expect(page.getByText("Plan modeling")).toBeVisible();
});
