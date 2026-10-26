import { expect, test } from "@playwright/test";

const TENANT_ID = process.env.PHASE51_TENANT_ID;
const PRODUCT_ID = process.env.PHASE51_PRODUCT_ID;
const ADMIN_EMAIL = process.env.PHASE51_ADMIN_EMAIL;
const ADMIN_PASSWORD = process.env.PHASE51_ADMIN_PASSWORD;

const requiredFixture = [TENANT_ID, PRODUCT_ID, ADMIN_EMAIL, ADMIN_PASSWORD];

const pages = [
  [`/admin/tenants/${TENANT_ID}/settings`, "Settings"],
  [`/admin/tenants/${TENANT_ID}/settings/api-keys`, "API keys"],
  [`/admin/tenants/${TENANT_ID}/knowledge/catalog`, "Catalog"],
  [`/admin/tenants/${TENANT_ID}/knowledge/catalog/${PRODUCT_ID}`, "Phase 51 Fixture Product"],
  [`/admin/tenants/${TENANT_ID}/knowledge/rag`, "RAG index"],
  [`/admin/tenants/${TENANT_ID}/integrations/connections`, "E-commerce connections"],
  [`/admin/tenants/${TENANT_ID}/integrations/sync-runs`, "Catalog sync runs"],
  ["/admin/economics", "Economics calculator"],
  ["/admin/runtime/models", "OpenRouter models"],
  ["/admin/system/jobs", "Oban jobs"]
];

const forbiddenStrings = [
  "PHASE51_EVIDENCE_PRIVATE_CUSTOMER_TEXT",
  "PHASE51_EVIDENCE_PRIVATE_PROVIDER_BODY",
  "PHASE51_EVIDENCE_SECOND_PRIVATE_PROVIDER_BODY",
  "PHASE51_EVIDENCE_PRIVATE_AUTHORIZATION",
  "PHASE51_PRIVATE_CONNECTION_CREDENTIAL"
];

async function login(page) {
  await page.goto("/admin/login", { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(/\/admin$/);
}

async function expectNoPageOverflow(page, path) {
  const dimensions = await page.evaluate(() => {
    const clientWidth = document.documentElement.clientWidth;
    const scrollWidth = document.documentElement.scrollWidth;
    const offenders = Array.from(document.querySelectorAll("body *"))
      .filter((element) => {
        const rect = element.getBoundingClientRect();
        const style = getComputedStyle(element);
        return (
          style.display !== "none" &&
          rect.width > 0 &&
          rect.height > 0 &&
          (rect.right > clientWidth + 2 || rect.left < -2)
        );
      })
      .slice(0, 12)
      .map((element) => {
        const rect = element.getBoundingClientRect();
        return {
          tag: element.tagName,
          id: element.id,
          className: String(element.className).slice(0, 160),
          left: Math.round(rect.left),
          right: Math.round(rect.right),
          width: Math.round(rect.width)
        };
      });

    return { clientWidth, scrollWidth, offenders };
  });

  expect(
    dimensions.scrollWidth,
    `${path} has page-level horizontal overflow: ${JSON.stringify(dimensions.offenders)}`
  ).toBeLessThanOrEqual(dimensions.clientWidth + 2);
}

async function expectSafePage(page) {
  const evidence = await page.evaluate(() => ({
    body: document.body.innerText,
    html: document.documentElement.innerHTML,
    url: window.location.href
  }));

  for (const value of forbiddenStrings) {
    expect(evidence.body).not.toContain(value);
    expect(evidence.html).not.toContain(value);
    expect(evidence.url).not.toContain(value);
  }

  expect(evidence.html).not.toMatch(/\bBearer\s+[A-Za-z0-9._~+\/=-]{8,}/i);
  expect(evidence.html).not.toMatch(/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]{16,}/i);
}

async function expectResponsiveRecords(page, path) {
  const mobile = page.viewportSize()?.width < 768;

  const selectors = new Map([
    [
      `/admin/tenants/${TENANT_ID}/settings`,
      mobile ? "#widget-origins article:visible" : "#widget-origins table:visible"
    ],
    [
      `/admin/tenants/${TENANT_ID}/settings/api-keys`,
      mobile ? "[data-api-key-id]:visible" : "section:has(#issued-tokens-title) table:visible"
    ],
    [
      `/admin/tenants/${TENANT_ID}/knowledge/catalog`,
      mobile ? "[data-catalog-product]:visible" : "section:has(#catalog-results-title) table:visible"
    ],
    [
      `/admin/tenants/${TENANT_ID}/knowledge/catalog/${PRODUCT_ID}`,
      mobile
        ? "section:has(#product-rag-chunks-title) article:visible"
        : "section:has(#product-rag-chunks-title) table:visible"
    ],
    [`/admin/tenants/${TENANT_ID}/knowledge/rag`, "#rag-attention-title:visible"],
    [`/admin/tenants/${TENANT_ID}/integrations/connections`, "form[id^=connection_]:visible"],
    [
      `/admin/tenants/${TENANT_ID}/integrations/sync-runs`,
      mobile ? "[data-sync-run]:visible" : "section:has(#sync-history-title) table:visible"
    ],
    ["/admin/economics", "#plan-modeling-title:visible"],
    [
      "/admin/runtime/models",
      mobile ? "[data-openrouter-model]:visible" : "section:has(#model-results-title) table:visible"
    ],
    ["/admin/system/jobs", "#queue-summary-title:visible"]
  ]);

  const selector = selectors.get(path);
  if (selector) await expect(page.locator(selector).first()).toBeVisible();
}

test("remaining admin surfaces fit all target viewports without leaking evidence", async ({
  page
}) => {
  test.skip(requiredFixture.some((value) => !value), "run the local Phase 51 fixture runner");
  test.setTimeout(120_000);

  const browserErrors = [];
  const failedRequests = [];
  const failedResponses = [];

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

  await login(page);

  for (const [path, heading] of pages) {
    await page.goto(path, { waitUntil: "domcontentloaded" });
    await expect(page.getByRole("heading", { name: heading, exact: true })).toBeVisible();
    await expect(page.locator("main#admin-main")).toBeVisible();
    await expectNoPageOverflow(page, path);
    await expectResponsiveRecords(page, path);
    await expectSafePage(page);

    const resources = await page.evaluate(() =>
      performance
        .getEntriesByType("resource")
        .map((entry) => ({ name: entry.name, transferSize: entry.transferSize }))
    );

    for (const resource of resources) {
      expect(resource.transferSize, `${resource.name} exceeded the 2 MiB QA budget`).toBeLessThan(
        2 * 1024 * 1024
      );
    }
  }

  expect(browserErrors, browserErrors.join("\n")).toEqual([]);
  expect(failedRequests, failedRequests.join("\n")).toEqual([]);
  expect(failedResponses, failedResponses.join("\n")).toEqual([]);
});
