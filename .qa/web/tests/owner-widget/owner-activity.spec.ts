import { expect, test, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";

interface OwnerFixture {
  owner: { email: string; password: string };
  tenant: { public_id: string; name: string };
}

const fixturePath = process.env.OWNER_WIDGET_QA_CONFIG;
if (!fixturePath) throw new Error("Private owner fixture is required");
const fixture: OwnerFixture = JSON.parse(readFileSync(fixturePath, "utf8"));
const activityPath = `/owner/stores/${fixture.tenant.public_id}/activity`;

async function openActivity(page: Page): Promise<void> {
  await page.goto("/owner/login");
  await page.getByLabel("Email address", { exact: true }).fill(fixture.owner.email);
  await page.getByLabel("Password", { exact: true }).fill(fixture.owner.password);
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(page.getByRole("heading", { name: "Stores", exact: true })).toBeVisible();
  await page.goto(activityPath);
  await expect(page.getByRole("heading", { name: "Activity", exact: true })).toBeVisible();
}

test("safe receipts preserve unknown facts and explicit zero without inventing a currency", async ({ page }) => {
  await openActivity(page);
  await expect(page.getByText(/Provider quota and reset:/)).toContainText("Unavailable");
  const unknownCosts = page.locator("[data-request-cost]").filter({ hasText: /^Unavailable$/ });
  const zeroCosts = page.locator("[data-request-cost]").filter({ hasText: /^0(?:\.0+)?$/ });
  expect(await unknownCosts.count()).toBeGreaterThanOrEqual(1);
  expect(await zeroCosts.count()).toBeGreaterThanOrEqual(1);
  expect(await page.locator("[data-request-input]").filter({ hasText: /^0$/ }).count()).toBeGreaterThanOrEqual(1);
  expect(await page.locator("[data-request-input]").filter({ hasText: /^Unavailable$/ }).count()).toBeGreaterThanOrEqual(1);
  expect(await page.locator("[data-request-currency]").filter({ hasText: /^Currency unavailable$/ }).count()).toBeGreaterThanOrEqual(2);
  await expect(page.getByRole("button", { name: /export|retry|replay/i })).toHaveCount(0);
});

test("activity filters retain their selection and reset through native navigation", async ({ page }) => {
  await openActivity(page);
  const to = new Date().toISOString().slice(0, 10);
  const from = new Date(Date.now() - 7 * 86400000).toISOString().slice(0, 10);
  await page.getByLabel("Request status", { exact: true }).selectOption("completed");
  await page.getByLabel("Request purpose", { exact: true }).selectOption("summary");
  await page.getByLabel("From date", { exact: true }).fill(from);
  await page.getByLabel("To date", { exact: true }).fill(to);
  await page.getByRole("button", { name: "Apply filters", exact: true }).click();
  await expect(page.getByLabel("Request status", { exact: true })).toHaveValue("completed");
  await expect(page.getByLabel("Request purpose", { exact: true })).toHaveValue("summary");
  await expect(page.getByLabel("From date", { exact: true })).toHaveValue(from);
  await expect(page.getByLabel("To date", { exact: true })).toHaveValue(to);
  await page.getByRole("link", { name: "Reset", exact: true }).click();
  await expect(page.getByLabel("Request status", { exact: true })).toHaveValue("");
  await expect(page.getByLabel("Request purpose", { exact: true })).toHaveValue("");
  expect(new URL(page.url()).search).toBe("");
});

test("phone activity keeps receipts and navigation within the viewport", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await openActivity(page);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1)).toBe(true);
  await expect(page.getByRole("navigation", { name: "Store workspace" }).getByRole("link", { name: "Activity", exact: true })).toHaveAttribute("aria-current", "page");
  await expect(page.locator("[data-request-cost]").first()).toBeVisible();
});
