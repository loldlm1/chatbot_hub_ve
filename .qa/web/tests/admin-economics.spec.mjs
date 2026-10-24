import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "https://localhost:4443";
const email = process.env.ADMIN_EMAIL;
const password = process.env.ADMIN_PASSWORD;

test("admin economics calculator renders the scenario workspace", async ({ page }) => {
  test.skip(!email || !password, "provide an owned local HTTPS owner fixture");
  await page.goto(`${BASE_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(email);
  await page.getByLabel("Password").fill(password);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/admin$/);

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
