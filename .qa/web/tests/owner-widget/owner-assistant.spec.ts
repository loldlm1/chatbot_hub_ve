import { expect, test, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";

const path = process.env.OWNER_WIDGET_QA_CONFIG;
if (!path) throw new Error("Private owner fixture required");
const fixture: { owner: { email: string; password: string }; tenant: { public_id: string }; inactive_tenant?: { public_id: string } } = JSON.parse(readFileSync(path, "utf8"));
const base = `/owner/stores/${fixture.tenant.public_id}`;

async function signIn(page: Page): Promise<void> {
  await page.goto("/owner/login");
  await page.getByLabel("Email address", { exact: true }).fill(fixture.owner.email);
  await page.getByLabel("Password", { exact: true }).fill(fixture.owner.password);
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(page.getByRole("heading", { name: "Stores", exact: true })).toBeVisible();
}

test("owner Assistant opens without creating a preview or exposing capability", async ({ page }) => {
  await signIn(page);
  let creations = 0;
  page.on("request", (request) => {
    if (request.method() === "POST" && new URL(request.url()).pathname === `${base}/preview/conversations`) creations += 1;
  });
  await page.goto(`${base}/assistant`);
  await expect(page.getByRole("heading", { name: "Assistant", exact: true })).toBeVisible();
  await expect(page.getByRole("button", { name: "Start new conversation", exact: true })).toBeVisible();
  await expect(page.getByRole("button", { name: "Help me find a product", exact: true })).toBeDisabled();
  expect(creations).toBe(0);
  expect(await page.evaluate(() => !document.documentElement.outerHTML.includes("X-Conversation-Capability"))).toBe(true);
});

test("explicit owner preview uses the shared widget with private cookie transport", async ({ page }) => {
  await signIn(page);
  await page.goto(`${base}/assistant`);
  const requests: { authorization: boolean; capability: boolean }[] = [];
  page.on("request", (request) => {
    if (request.url().includes("/preview/conversations")) {
      const headers = request.headers();
      requests.push({ authorization: !!headers.authorization, capability: !!headers["x-conversation-capability"] });
    }
  });
  const start = page.getByRole("button", { name: "Start new conversation", exact: true });
  await expect(start).toBeEnabled();
  await start.click();
  await expect(page.locator("[data-owner-assistant]").getByRole("textbox", { name: "Message", exact: true })).toBeEnabled();
  await page.locator("[data-owner-assistant]").getByRole("textbox", { name: "Message", exact: true }).fill("Synthetic product question");
  await page.locator("[data-owner-assistant]").getByRole("button", { name: "Send", exact: true }).click();
  await expect(page.locator("[data-owner-assistant]").getByText("Respuesta sintética del catálogo.", { exact: true })).toBeVisible();
  await expect(page.locator("[data-owner-assistant]").getByText("Response complete", { exact: true })).toBeVisible();
  expect(requests.length).toBeGreaterThanOrEqual(3);
  expect(requests.every((request) => !request.authorization && !request.capability)).toBe(true);
});

test("inactive store offers setup guidance and cannot start a preview", async ({ page }) => {
  test.skip(!fixture.inactive_tenant, "Inactive fixture unavailable");
  await signIn(page);
  await page.goto(`/owner/stores/${fixture.inactive_tenant!.public_id}/assistant`);
  await expect(page.getByRole("button", { name: "Start new conversation", exact: true })).toBeDisabled();
  await expect(page.getByText("Setup required", { exact: true })).toBeVisible();
  await expect(page.getByRole("link", { name: "Review store setup", exact: true })).toBeVisible();
});

test("preview_changed stays explicit and never binds the new owner preview automatically", async ({ page }) => {
  await signIn(page);
  await page.goto(`${base}/assistant`);
  await page.getByRole("button", { name: "Start new conversation", exact: true }).click();
  await page.route(`${base}/preview/conversations/*/turns`, (route) => route.fulfill({ status: 409, contentType: "application/json", body: JSON.stringify({ error: { code: "preview_changed" } }) }));
  const widget = page.locator("[data-owner-assistant]");
  await widget.getByRole("textbox", { name: "Message", exact: true }).fill("Synthetic question");
  await widget.getByRole("button", { name: "Send", exact: true }).click();
  await expect(widget.getByText(/This conversation or response changed/)).toBeVisible();
  await expect(widget.getByRole("textbox", { name: "Message", exact: true })).toBeDisabled();
  await expect(widget.getByRole("button", { name: "Start new conversation", exact: true })).toBeVisible();
});
