import { expect, test, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";

interface OwnerFixture {
  origin: string;
  owner: { email: string; password: string };
  tenant: { public_id: string; name: string };
}

const fixturePath = process.env.OWNER_WIDGET_QA_CONFIG;
if (!fixturePath) throw new Error("Private owner fixture is required");
const fixture: OwnerFixture = JSON.parse(readFileSync(fixturePath, "utf8"));

async function signIn(page: Page): Promise<void> {
  await page.goto("/owner/login");
  await page.getByLabel("Email address", { exact: true }).fill(fixture.owner.email);
  await page.getByLabel("Password", { exact: true }).fill(fixture.owner.password);
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(page.getByRole("heading", { name: "Stores", exact: true })).toBeVisible();
}

async function expectNoOverflow(page: Page): Promise<void> {
  const overflow = await page.evaluate(() =>
    document.documentElement.scrollWidth - document.documentElement.clientWidth,
  );
  expect(overflow).toBeLessThanOrEqual(1);
}

test("anonymous owner pages lead to an accessible sign-in form", async ({ page }) => {
  await page.goto("/owner/stores");
  await expect(page).toHaveURL(/\/owner\/login(?:\?|$)/);
  await expect(page).toHaveTitle("Sign in · VE Assistant");
  await expect(page.getByLabel("Email address", { exact: true })).toHaveAttribute("autocomplete", "username");
  await expect(page.getByLabel("Password", { exact: true })).toHaveAttribute("autocomplete", "current-password");

  await page.keyboard.press("Tab");
  await expect(page.getByRole("link", { name: "Skip to content" })).toBeFocused();
  await page.keyboard.press("Enter");
  await expect(page.locator("#owner-main")).toBeFocused();
  await page.getByLabel("Password", { exact: true }).fill("synthetic-reveal-check");
  await page.getByRole("button", { name: "Show password" }).click();
  await expect(page.getByLabel("Password", { exact: true })).toHaveAttribute("type", "text");
  await page.getByRole("button", { name: "Hide password" }).click();
  await expect(page.getByLabel("Password", { exact: true })).toHaveAttribute("type", "password");
});

test("failed sign-in associates its safe error with the fields", async ({ page }) => {
  await page.goto("/owner/login");
  await page.getByLabel("Email address", { exact: true }).fill("absent-owner@example.test");
  await page.getByLabel("Password", { exact: true }).fill("synthetic-invalid-password");
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(page.getByRole("alert")).toBeVisible();
  await expect(page.getByLabel("Email address", { exact: true })).toHaveAttribute("aria-invalid", "true");
  await expect(page.getByLabel("Password", { exact: true })).toHaveAttribute("aria-describedby", /owner-login-error/);
  await expect(page.getByLabel("Password", { exact: true })).toHaveValue("");
  await expect(page.getByRole("alert")).toBeFocused();
});

for (const viewport of [
  { name: "desktop", width: 1440, height: 1000 },
  { name: "phone", width: 390, height: 844 },
  { name: "short phone", width: 375, height: 430 },
]) {
  test(`owner search and sign-out work on ${viewport.name}`, async ({ page }) => {
    await page.setViewportSize({ width: viewport.width, height: viewport.height });
    await page.goto("/owner/login");
    await expectNoOverflow(page);
    await signIn(page);
    const list = page.getByRole("region", { name: "Store list" });
    await expect(list.getByText(fixture.tenant.name, { exact: true })).toBeVisible();
    await expect(list.getByText(fixture.tenant.public_id, { exact: false })).toBeVisible();
    await expect(page.getByRole("navigation", { name: "Owner navigation" }).getByRole("link", { name: "Stores", exact: true })).toHaveAttribute("aria-current", "page");
    await expectNoOverflow(page);

    await page.getByRole("searchbox", { name: "Search stores" }).fill("__qa_no_store_matches__");
    await page.getByRole("button", { name: "Search", exact: true }).click();
    await expect(page.getByRole("heading", { name: "No matching stores" })).toBeVisible();
    await expect(page.getByRole("searchbox", { name: "Search stores" })).toHaveValue("__qa_no_store_matches__");
    await expectNoOverflow(page);
    await page.getByRole("link", { name: "View all stores" }).click();
    await expect(page.getByText(fixture.tenant.name, { exact: true })).toBeVisible();

    await page.getByRole("button", { name: "Sign out", exact: true }).click();
    await expect(page.getByRole("heading", { name: "Sign in", exact: true })).toBeVisible();
    await page.goto("/owner/stores");
    await expect(page).toHaveURL(/\/owner\/login(?:\?|$)/);
  });
}

test("native sign-in, search and sign-out remain usable without JavaScript", async ({ browser }) => {
  const context = await browser.newContext({ baseURL: fixture.origin, javaScriptEnabled: false });
  try {
    const page = await context.newPage();
    await page.goto("/owner/login");
    await expect(page.getByRole("button", { name: "Show password" })).toBeHidden();
    await signIn(page);
    await page.getByRole("searchbox", { name: "Search stores" }).fill(fixture.tenant.name);
    await page.getByRole("button", { name: "Search", exact: true }).click();
    await expect(page.getByText(fixture.tenant.name, { exact: true })).toBeVisible();
    await page.getByRole("button", { name: "Sign out", exact: true }).click();
    await expect(page.getByRole("heading", { name: "Sign in", exact: true })).toBeVisible();
  } finally {
    await context.close();
  }
});
