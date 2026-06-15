import { expect, test } from "@playwright/test";

const TENANT_ID = process.env.PHASE51_TENANT_ID;
const TENANT_PUBLIC_ID = process.env.PHASE51_TENANT_PUBLIC_ID;
const SESSION_ID = process.env.PHASE51_SESSION_ID;
const TURN_ID = process.env.PHASE51_TURN_ID;
const ATTEMPT_ID = process.env.PHASE51_ATTEMPT_ID;
const SECOND_ATTEMPT_ID = process.env.PHASE51_SECOND_ATTEMPT_ID;
const ADMIN_EMAIL = process.env.PHASE51_ADMIN_EMAIL;
const ADMIN_PASSWORD = process.env.PHASE51_ADMIN_PASSWORD;

const requiredFixture = [
  TENANT_ID,
  TENANT_PUBLIC_ID,
  SESSION_ID,
  TURN_ID,
  ATTEMPT_ID,
  SECOND_ATTEMPT_ID,
  ADMIN_EMAIL,
  ADMIN_PASSWORD
];

const forbiddenStrings = [
  "PHASE51_EVIDENCE_PRIVATE_CUSTOMER_TEXT",
  "PHASE51_EVIDENCE_PRIVATE_PROVIDER_BODY",
  "PHASE51_EVIDENCE_SECOND_PRIVATE_PROVIDER_BODY",
  "PHASE51_EVIDENCE_PRIVATE_AUTHORIZATION",
  "Provider request JSON",
  "Provider output JSON",
  "Exact backend request body"
];

async function login(page) {
  await page.goto("/admin/login", { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/admin$/);
}

async function downloadText(page, linkName) {
  const [download] = await Promise.all([
    page.waitForEvent("download"),
    page.getByRole("link", { name: linkName, exact: true }).click()
  ]);

  const stream = await download.createReadStream();
  const chunks = [];

  for await (const chunk of stream) chunks.push(chunk);

  const result = {
    filename: download.suggestedFilename(),
    content: Buffer.concat(chunks).toString("utf8")
  };

  await download.delete();
  return result;
}

function expectSanitized(content) {
  for (const forbidden of forbiddenStrings) expect(content).not.toContain(forbidden);
  expect(content).not.toMatch(/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/i);
  expect(content).not.toMatch(/\bBearer\s+[A-Za-z0-9._~+\/=-]{8,}/i);
}

test("owner can copy, compare, and download bounded safe evidence", async ({ page }, testInfo) => {
  test.skip(!["chromium", "phone"].includes(testInfo.project.name), "desktop and phone only");
  test.skip(requiredFixture.some((value) => !value), "run the local Phase 51 fixture runner");
  test.setTimeout(90_000);

  await page.addInitScript(() => {
    Object.defineProperty(navigator, "clipboard", {
      configurable: true,
      value: {
        writeText: async (text) => {
          window.__phase51CopiedText = text;
        }
      }
    });
  });

  await login(page);

  await page.goto(`/admin/tenants/${TENANT_ID}/turns/${TURN_ID}`, {
    waitUntil: "domcontentloaded"
  });

  const runtimeCapabilities = page.locator("[data-runtime-capabilities]");
  await expect(runtimeCapabilities.getByRole("heading", { name: "Runtime capabilities" })).toBeVisible();
  await expect(runtimeCapabilities.getByText("Currently unavailable")).toBeVisible();
  await expect(runtimeCapabilities.getByText("add_to_cart")).toBeVisible();
  await expect(runtimeCapabilities.getByText("raw_credentials")).toBeVisible();

  const firstCompare = page.getByRole("button", { name: `Attempt ${ATTEMPT_ID}`, exact: true });
  const secondCompare = page.getByRole("button", {
    name: `Attempt ${SECOND_ATTEMPT_ID}`,
    exact: true
  });

  await firstCompare.focus();
  await expect(firstCompare).toBeFocused();
  await firstCompare.press("Space");
  await secondCompare.click();

  await expect(page.locator(`[data-compared-attempt="${ATTEMPT_ID}"]:visible`)).toBeVisible();
  await expect(page.locator(`[data-compared-attempt="${SECOND_ATTEMPT_ID}"]:visible`)).toBeVisible();
  await expect(page).toHaveURL(/compare=/);

  const turnDownload = await downloadText(page, "Export safe JSON");
  expect(turnDownload.filename).toContain(TENANT_PUBLIC_ID);
  expect(turnDownload.filename).toContain("-turn-");
  expect(turnDownload.filename).toMatch(/\.json$/);
  expectSanitized(turnDownload.content);

  await page.goto(`/admin/tenants/${TENANT_ID}/attempts/${ATTEMPT_ID}`, {
    waitUntil: "domcontentloaded"
  });

  const copyButton = page.getByRole("button", { name: "Copy Raw safe metadata", exact: true });
  await copyButton.focus();
  await expect(copyButton).toBeFocused();
  await copyButton.press("Enter");
  await expect(page.locator('[data-copy-status-for="attempt-raw-safe-metadata"]')).toHaveText(
    "Copied safe evidence."
  );

  const copiedText = await page.evaluate(() => window.__phase51CopiedText || "");
  expect(copiedText).toContain("attempt");
  expectSanitized(copiedText);

  const attemptDownload = await downloadText(page, "Export safe JSON");
  expect(attemptDownload.filename).toContain("-attempt-");
  expect(attemptDownload.filename).toMatch(/\.json$/);
  expectSanitized(attemptDownload.content);

  await page.goto(`/admin/tenants/${TENANT_ID}/conversations/${SESSION_ID}`, {
    waitUntil: "domcontentloaded"
  });

  const sessionDownload = await downloadText(page, "Export safe JSON");
  expect(sessionDownload.filename).toContain("-session-");
  expect(sessionDownload.filename).toMatch(/\.json$/);
  expectSanitized(sessionDownload.content);

  await page.goto(`/admin/tenants/${TENANT_ID}/llm-operations`, {
    waitUntil: "domcontentloaded"
  });

  const analyticsDownload = await downloadText(page, "Export aggregate CSV");
  expect(analyticsDownload.filename).toContain("-analytics-");
  expect(analyticsDownload.filename).toMatch(/\.csv$/);
  expect(analyticsDownload.content).toContain('"date","attempts","succeeded","failed"');
  expectSanitized(analyticsDownload.content);

  const html = await page.locator("body").innerText();
  expectSanitized(html);
});
