import { expect, test } from "@playwright/test";

const TENANT_ID = process.env.PHASE51_TENANT_ID;
const TENANT_NAME = process.env.PHASE51_TENANT_NAME;
const SESSION_ID = process.env.PHASE51_SESSION_ID;
const TURN_ID = process.env.PHASE51_TURN_ID;
const ATTEMPT_ID = process.env.PHASE51_ATTEMPT_ID;
const ADMIN_EMAIL = process.env.PHASE51_ADMIN_EMAIL;
const ADMIN_PASSWORD = process.env.PHASE51_ADMIN_PASSWORD;

const requiredFixture = {
  PHASE51_TENANT_ID: TENANT_ID,
  PHASE51_TENANT_NAME: TENANT_NAME,
  PHASE51_SESSION_ID: SESSION_ID,
  PHASE51_TURN_ID: TURN_ID,
  PHASE51_ATTEMPT_ID: ATTEMPT_ID,
  PHASE51_ADMIN_EMAIL: ADMIN_EMAIL,
  PHASE51_ADMIN_PASSWORD: ADMIN_PASSWORD
};

const pages = [
  ["/admin", "Operations dashboard"],
  [() => `/admin/tenants/${TENANT_ID}`, () => TENANT_NAME],
  [() => `/admin/tenants/${TENANT_ID}/chat-sessions/${SESSION_ID}`, "Chat session audit"],
  [() => `/admin/tenants/${TENANT_ID}/chat-turns/${TURN_ID}`, "Chat turn audit"],
  [() => `/admin/tenants/${TENANT_ID}/llm-attempts/${ATTEMPT_ID}`, "LLM attempt audit"],
  ["/admin/openrouter-models", "OpenRouter models"],
  ["/admin/economics", "Economics calculator"],
  ["/admin/jobs", "Oban jobs"]
];

function fixtureIsComplete() {
  return Object.values(requiredFixture).every((value) => value);
}

function pathFor(value) {
  return typeof value === "function" ? value() : value;
}

async function measureDocumentOverflow(page, path) {
  const dimensions = await page.evaluate(() => ({
    clientWidth: document.documentElement.clientWidth,
    scrollWidth: document.documentElement.scrollWidth
  }));
  const overflow = Math.max(0, dimensions.scrollWidth - dimensions.clientWidth);

  expect(
    overflow,
    `${path} overflow exceeded two full viewports`
  ).toBeLessThanOrEqual(dimensions.clientWidth * 2);

  return { path, overflow };
}

test("owner can traverse the Phase 51 admin baseline", async ({ page }, testInfo) => {
  test.skip(!fixtureIsComplete(), "run the local Phase 51 fixture runner or provide fixture env");

  const browserErrors = [];
  const failedRequests = [];
  const failedResponses = [];
  const documentOverflows = [];

  page.on("console", (message) => {
    if (message.type() === "error") browserErrors.push(message.text());
  });
  page.on("pageerror", (error) => browserErrors.push(error.message));
  page.on("requestfailed", (request) => {
    failedRequests.push(`${request.method()} ${request.url()} ${request.failure()?.errorText || ""}`);
  });
  page.on("response", (response) => {
    if (response.status() >= 400) {
      failedResponses.push(`${response.status()} ${response.request().method()} ${response.url()}`);
    }
  });

  await page.goto("/admin/login", { waitUntil: "domcontentloaded" });
  await expect(page.getByRole("heading", { name: "Admin login" })).toBeVisible();
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/admin$/);

  for (const [pathValue, headingValue] of pages) {
    const path = pathFor(pathValue);
    const heading = pathFor(headingValue);

    await page.goto(path, { waitUntil: "domcontentloaded" });
    await expect(page.locator("main")).toBeVisible();
    await expect(page.getByRole("heading", { name: heading, exact: true })).toBeVisible();
    await expect(page.getByRole("navigation")).toBeVisible();

    const overflow = await measureDocumentOverflow(page, path);
    if (overflow.overflow > 2) documentOverflows.push(overflow);
  }

  testInfo.annotations.push({
    type: "known-document-overflow",
    description: JSON.stringify(documentOverflows)
  });

  expect(browserErrors, browserErrors.join("\n")).toEqual([]);
  expect(failedRequests, failedRequests.join("\n")).toEqual([]);
  expect(failedResponses, failedResponses.join("\n")).toEqual([]);
});
