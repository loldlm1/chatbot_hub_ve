import { expect, test, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";

interface OwnerFixture {
  origin: string;
  owner: { email: string; password: string };
  tenant: { public_id: string; name: string };
  inactive_tenant?: { public_id: string; name: string };
}

const fixturePath = process.env.OWNER_WIDGET_QA_CONFIG;
if (!fixturePath) throw new Error("Private owner fixture is required");
const fixture: OwnerFixture = JSON.parse(readFileSync(fixturePath, "utf8"));
const storeBase = `/owner/stores/${fixture.tenant.public_id}`;

// Failure snapshots include textarea values even with screenshots/traces off.
// Exercise real server key IDs and lifecycle, but never deliver a usable key to
// the browser fixture or its diagnostic artifacts.
test.beforeEach(async ({ page }) => {
  await page.route("**/owner/stores/*/keys{,/*/rotate}", async (route) => {
    const response = await route.fetch();
    if (response.status() !== 201) return route.fulfill({ response });
    const body = await response.json();
    delete body.raw_token;
    await route.fulfill({ response, json: { ...body, raw_token: "NONCREDENTIAL_BROWSER_FIXTURE" } });
    await response.dispose();
  });
});

async function signIn(page: Page): Promise<void> {
  await page.goto("/owner/login");
  await page.getByLabel("Email address", { exact: true }).fill(fixture.owner.email);
  await page.getByLabel("Password", { exact: true }).fill(fixture.owner.password);
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(page.getByRole("heading", { name: "Stores", exact: true })).toBeVisible();
}

async function openSection(page: Page, id: string): Promise<void> {
  const details = page.locator(`#${id}`);
  if ((await details.getAttribute("open")) === null) await details.locator(":scope > summary").click();
}

async function createStore(page: Page): Promise<string> {
  await signIn(page);
  await page.getByText("Add a store", { exact: true }).click();
  await page.getByLabel("Store name", { exact: true }).fill(`Synthetic UI store ${Date.now()}`);
  await page.getByRole("button", { name: "Create store", exact: true }).click();
  await expect(page.getByRole("heading", { name: "Setup", exact: true })).toBeVisible();
  return new URL(page.url()).pathname.replace(/\/setup$/, "");
}

test("store expertise saves safely and validation preserves allowed input", async ({ page }) => {
  await createStore(page);
  await openSection(page, "expertise");
  await page.getByLabel("Use store expertise", { exact: true }).selectOption("true");
  await page.getByLabel("Store domain", { exact: true }).fill("Outdoor goods");
  await page.getByLabel("Customer goals", { exact: true }).fill("Choose suitable equipment\nCompare practical options");
  await page.getByRole("button", { name: "Save expertise", exact: true }).click();
  await openSection(page, "expertise");
  await expect(page.getByLabel("Store domain", { exact: true })).toHaveValue("Outdoor goods");
  await expect(page.getByLabel("Use store expertise", { exact: true })).toHaveValue("true");
  const tooMany = Array.from({ length: 9 }, (_, index) => `Synthetic goal ${index + 1}`).join("\n");
  await page.getByLabel("Customer goals", { exact: true }).fill(tooMany);
  await page.getByRole("button", { name: "Save expertise", exact: true }).click();
  await expect(page.getByRole("alert")).toBeVisible();
  await expect(page.getByRole("alert")).toBeFocused();
  await expect(page.getByLabel("Customer goals", { exact: true })).toHaveValue(tooMany);
  await expect(page.locator("#expertise")).toHaveAttribute("open", "");
});

test("organization creation and assignment are separate explicit actions", async ({ page }) => {
  await createStore(page);
  await openSection(page, "organization");
  const name = `Synthetic UI group ${Date.now()}`;
  await page.getByLabel("Organization name", { exact: true }).fill(name);
  await page.getByLabel("Group type", { exact: true }).selectOption("network");
  await page.getByRole("button", { name: "Create organization", exact: true }).click();
  await openSection(page, "organization");
  const id = await page.locator("#owner-organizations option").filter({ hasText: name }).getAttribute("value");
  if (!id) throw new Error("Synthetic organization ID was not returned");
  await expect(page.getByRole("button", { name: "Assign organization", exact: true })).toBeVisible();
  await page.getByLabel("Organization public ID", { exact: true }).fill(id);
  await page.getByRole("button", { name: "Assign organization", exact: true }).click();
  await openSection(page, "organization");
  await expect(page.locator("#organization .owner-facts").getByText(name, { exact: true })).toBeVisible();
  await expect(page.getByRole("button", { name: "Assign organization", exact: true })).toHaveCount(0);
});

test("phone setup supports exact origins without overflow or dispatch controls", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  const base = await createStore(page);
  await openSection(page, "origins");
  const origin = `https://synthetic-${Date.now()}.example.test`;
  await page.getByLabel("Website origin", { exact: true }).fill(origin);
  await page.getByRole("button", { name: "Add origin", exact: true }).click();
  await openSection(page, "origins");
  await expect(page.locator("#origins").getByText(origin, { exact: true })).toBeVisible();
  await page.getByRole("button", { name: `Disable origin ${origin}`, exact: true }).click();
  await openSection(page, "origins");
  await expect(page.locator("#origins").getByText("Disabled", { exact: true })).toBeVisible();
  await openSection(page, "private-setup");
  await expect(page.getByRole("button", { name: /sync|recover|connect provider/i })).toHaveCount(0);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1)).toBe(true);
  await expect(page.getByRole("navigation", { name: "Store workspace" }).getByRole("link", { name: "Activity", exact: true })).toHaveAttribute("href", `${base}/activity`);
});

test("one-time keys clear on refresh and rotation requires explicit old-key revocation", async ({ page }) => {
  await createStore(page);
  await openSection(page, "keys");
  const name = `Synthetic browser key ${Date.now()}`;
  await page.getByLabel("Key name", { exact: true }).fill(name);
  await page.getByLabel("Purpose", { exact: true }).selectOption("widget_chat");
  await page.getByRole("button", { name: "Create key", exact: true }).click();
  await expect(page.getByRole("heading", { name: "Save your new key" })).toBeVisible();
  expect(await page.locator("[data-key-token]").evaluate((element) => (element as HTMLTextAreaElement).value.length > 0)).toBe(true);
  expect(await page.evaluate(() => localStorage.length === 0 && sessionStorage.length === 0)).toBe(true);
  await page.getByRole("button", { name: "Done / refresh list", exact: true }).click();
  await openSection(page, "keys");
  expect(await page.locator("[data-key-token]").evaluate((element) => (element as HTMLTextAreaElement).value.length === 0)).toBe(true);
  await expect(page.getByRole("button", { name: "Create key", exact: true })).toBeEnabled();
  const row = page.locator("[data-key-id]").filter({ hasText: name });
  const id = await row.getAttribute("data-key-id");
  if (!id || !/^[0-9]+$/.test(id)) throw new Error("Synthetic key ID was not returned");
  await row.getByRole("button", { name: `Rotate key ${name}`, exact: true }).click();
  await expect(page.getByRole("heading", { name: "Save your new key" })).toBeVisible();
  await page.getByRole("button", { name: "Done / refresh list", exact: true }).click();
  await openSection(page, "keys");
  const original = page.locator(`[data-key-id="${id}"]`);
  await expect(original.getByText("Active", { exact: true })).toBeVisible();
  await original.locator(".owner-key-confirm > summary").click();
  await original.getByRole("button", { name: "Confirm revoke", exact: true }).click();
  await openSection(page, "keys");
  await expect(page.locator(`[data-key-id="${id}"]`).getByText("Revoked", { exact: true })).toBeVisible();
});

test("a failed key response stays explicit and is never automatically retried", async ({ page }) => {
  const base = await createStore(page);
  await openSection(page, "keys");
  let attempts = 0;
  await page.route(`**${base}/keys`, async (route) => {
    attempts += 1;
    await route.abort("failed");
  });
  await page.getByLabel("Key name", { exact: true }).fill("Synthetic uncertain key");
  await page.getByRole("button", { name: "Create key", exact: true }).click();
  await expect(page.locator("[data-key-error]")).toContainText("The result could not be confirmed");
  await expect(page.locator("[data-key-error]")).toBeFocused();
  await expect(page.locator("[data-key-handoff]")).toBeHidden();
  expect(attempts).toBe(1);
});

test("an accepted key with a lost response is reconciled by a fresh list without retry", async ({ page }) => {
  const base = await createStore(page);
  await openSection(page, "keys");
  let attempts = 0;
  await page.route(`**${base}/keys`, async (route) => {
    attempts += 1;
    const response = await route.fetch();
    if (response.status() !== 201) throw new Error("Synthetic key was not accepted");
    await response.dispose();
    await route.abort("failed");
  });
  const name = `Synthetic lost-response key ${Date.now()}`;
  await page.getByLabel("Key name", { exact: true }).fill(name);
  await page.getByRole("button", { name: "Create key", exact: true }).click();
  await expect(page.locator("[data-key-error]")).toContainText("The result could not be confirmed");
  await page.getByRole("link", { name: "Refresh key list", exact: true }).click();
  await expect(page.locator("[data-key-id]").filter({ hasText: name })).toBeVisible();
  await expect(page.getByRole("button", { name: "Create key", exact: true })).toBeEnabled();
  await expect(page.locator("[data-key-handoff]")).toBeHidden();
  expect(attempts).toBe(1);
});

test("inactive stores expose a read-only setup summary", async ({ page }) => {
  test.skip(!fixture.inactive_tenant, "Owned inactive-store fixture required");
  await signIn(page);
  await page.goto(`/owner/stores/${fixture.inactive_tenant!.public_id}/setup`);
  await expect(page.getByText(/Setup is read-only while the store is inactive/)).toBeVisible();
  await expect(page.getByLabel("Store name", { exact: true })).toBeDisabled();
  await openSection(page, "keys");
  await expect(page.getByRole("button", { name: "Create key", exact: true })).toBeDisabled();
});

test("native setup forms work without JavaScript and key mutation stays disabled", async ({ browser }) => {
  const context = await browser.newContext({ baseURL: fixture.origin, javaScriptEnabled: false });
  try {
    const page = await context.newPage();
    await signIn(page);
    await page.goto(`${storeBase}/setup`);
    await openSection(page, "keys");
    await expect(page.getByText(/JavaScript is required to create, rotate or revoke keys/)).toBeVisible();
    await expect(page.getByRole("button", { name: "Create key", exact: true })).toBeDisabled();
    await expect(page.getByRole("button", { name: "Save store details", exact: true })).toBeEnabled();
  } finally {
    await context.close();
  }
});
