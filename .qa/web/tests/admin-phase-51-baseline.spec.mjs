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

const primaryDestinations = [
  ["Overview", "/admin"],
  ["Tenants", "/admin/tenants"],
  ["Economics", "/admin/economics"],
  ["OpenRouter models", "/admin/openrouter-models"],
  ["Jobs", "/admin/jobs"]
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

function currentPrimaryLabel(path) {
  if (path.startsWith("/admin/tenants")) return "Tenants";
  if (path === "/admin/economics") return "Economics";
  if (path === "/admin/openrouter-models") return "OpenRouter models";
  if (path === "/admin/jobs") return "Jobs";
  return "Overview";
}

async function verifyResponsiveShell(page, path) {
  const viewport = page.viewportSize();
  const mobile = viewport && viewport.width < 1024;
  const nav = page.locator(`[data-admin-nav="${mobile ? "mobile" : "desktop"}"]`);

  if (mobile) {
    const trigger = page.locator("details.admin-mobile-menu > summary");
    await trigger.focus();
    await expect(trigger).toBeFocused();
    await trigger.click();
  }

  await expect(nav).toBeVisible();

  for (const [label, href] of primaryDestinations) {
    const link = nav.getByRole("link", { name: label, exact: true });
    await expect(link).toBeVisible();
    await expect(link).toHaveAttribute("href", href);
  }

  await expect(
    nav.getByRole("link", { name: currentPrimaryLabel(path), exact: true })
  ).toHaveAttribute("aria-current", "page");

  await expect(page.getByRole("navigation", { name: "Breadcrumb" })).toBeVisible();

  if (mobile) {
    await expect(page.getByText("Owner session", { exact: true })).toBeVisible();
  } else {
    await expect(page.getByText("Signed in as owner", { exact: true })).toBeVisible();
  }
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
    await verifyResponsiveShell(page, path);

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
