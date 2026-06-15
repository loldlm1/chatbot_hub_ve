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
  ["/admin", "Operations overview"],
  ["/admin/analytics", "Analytics"],
  [() => `/admin/tenants/${TENANT_ID}`, () => TENANT_NAME],
  [() => `/admin/tenants/${TENANT_ID}/conversations`, "Conversations"],
  [() => `/admin/tenants/${TENANT_ID}/llm-operations`, "LLM operations"],
  [() => `/admin/tenants/${TENANT_ID}/knowledge/catalog`, "Catalog"],
  [() => `/admin/tenants/${TENANT_ID}/integrations/connections`, "E-commerce connections"],
  [() => `/admin/tenants/${TENANT_ID}/settings`, "Settings"],
  [() => `/admin/tenants/${TENANT_ID}/conversations/${SESSION_ID}`, "Session workspace"],
  [() => `/admin/tenants/${TENANT_ID}/turns/${TURN_ID}`, "Turn workspace"],
  [() => `/admin/tenants/${TENANT_ID}/attempts/${ATTEMPT_ID}`, "LLM attempt inspector"],
  ["/admin/runtime/models", "OpenRouter models"],
  ["/admin/economics", "Economics calculator"],
  ["/admin/system/jobs", "Oban jobs"]
];

const primaryDestinations = [
  ["Overview", "/admin"],
  ["Tenants", "/admin/tenants"],
  ["Analytics", "/admin/analytics"],
  ["Economics", "/admin/economics"],
  ["OpenRouter models", "/admin/runtime/models"],
  ["Jobs", "/admin/system/jobs"]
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
  if (path === "/admin/analytics") return "Analytics";
  if (path === "/admin/economics") return "Economics";
  if (path === "/admin/runtime/models") return "OpenRouter models";
  if (path === "/admin/system/jobs") return "Jobs";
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

async function verifyTenantWorkspace(page, path) {
  if (!path.startsWith(`/admin/tenants/${TENANT_ID}`)) return;

  const tenantRoot = `/admin/tenants/${TENANT_ID}`;
  const workspace = page.locator(`[data-tenant-workspace="${TENANT_ID}"]`);
  const viewport = page.viewportSize();
  const mobile = viewport && viewport.width < 1024;

  await expect(workspace).toBeVisible();
  await expect(workspace.getByText(TENANT_NAME, { exact: true })).toBeVisible();
  await expect(workspace.getByRole("button", { name: "Copy tenant public ID" })).toBeVisible();
  await expect(workspace.getByText("Active", { exact: true })).toBeVisible();

  const destinations = [
    ["Overview", tenantRoot],
    ["Conversations", `${tenantRoot}/conversations`],
    ["LLM Operations", `${tenantRoot}/llm-operations`],
    ["Knowledge", `${tenantRoot}/knowledge/catalog`],
    ["Integrations", `${tenantRoot}/integrations/connections`],
    ["Settings", `${tenantRoot}/settings`]
  ];

  if (mobile) {
    const selector = workspace.getByLabel("Workspace section", { exact: true });
    await expect(selector).toBeVisible();

    for (const [label, href] of destinations) {
      const option = selector.locator(`option[value="${href}"]`);
      await expect(option).toHaveText(label);
    }
  } else {
    const navigation = workspace.getByRole("navigation", { name: "Tenant workspace sections" });
    await expect(navigation).toBeVisible();

    for (const [label, href] of destinations) {
      const link = navigation.getByRole("link", { name: label, exact: true });
      await expect(link).toHaveAttribute("href", href);
    }

    await expect(workspace.locator('a[aria-current="page"]')).toHaveCount(1);
  }
}

async function verifyOperationsOverview(page, path, testInfo) {
  if (path !== "/admin") return;

  await expect(page.locator('[data-overall-health="critical"]')).toBeVisible();
  await expect(page.getByRole("heading", { name: "Priority alerts", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Tenant health", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Compact operating metrics", exact: true })).toBeVisible();
  await expect(page.getByText("Unrecovered LLM failures", { exact: true })).toBeVisible();

  const viewport = page.viewportSize();
  const tenantRecord =
    viewport && viewport.width < 768
      ? page.locator(`article[data-tenant-id="${TENANT_ID}"]`)
      : page.locator(`tr[data-tenant-id="${TENANT_ID}"]`);

  await expect(tenantRecord).toBeVisible();
  await expect(page.getByRole("combobox", { name: "Tenant health", exact: true })).toBeVisible();
  await expect(page.getByRole("combobox", { name: "Recovery", exact: true })).toBeVisible();

  if (["chromium", "phone"].includes(testInfo.project.name)) {
    await testInfo.attach(`operations-overview-${testInfo.project.name}`, {
      body: await page.screenshot({ fullPage: true }),
      contentType: "image/png"
    });
  }
}

async function verifyTenantOverview(page, path) {
  if (path !== `/admin/tenants/${TENANT_ID}`) return;

  await expect(page.locator('[data-tenant-overall-health="attention"]')).toBeVisible();
  await expect(page.getByRole("heading", { name: "Open a tenant workspace", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Health by operational area", exact: true })).toBeVisible();
  await expect(page.locator('[data-workspace-destination="settings"]')).toHaveAttribute(
    "href",
    `/admin/tenants/${TENANT_ID}/settings`
  );
  await expect(
    page.getByRole("heading", { name: "Failed LLM attempt", exact: true }).first()
  ).toBeVisible();
}

async function verifyAnalytics(page, path) {
  const globalPath = "/admin/analytics";
  const tenantPath = `/admin/tenants/${TENANT_ID}/llm-operations`;

  if (![globalPath, tenantPath].includes(path)) return;

  await expect(page.locator("[data-analytics-workspace]")).toBeVisible();
  await expect(page.getByRole("heading", { name: "Reliability summary", exact: true })).toBeVisible();
  await expect(page.getByText("First-pass success", { exact: true })).toBeVisible();
  await expect(page.getByText("Recovered success", { exact: true })).toBeVisible();
  await expect(page.getByText("Wall latency p50 / p95", { exact: true })).toBeVisible();
  await expect(page.getByText("Provider latency p50 / p95", { exact: true })).toBeVisible();
  await expect(
    page.getByRole("heading", { name: "Coverage and earliest reliable dates", exact: true })
  ).toBeVisible();
  await expect(page.getByRole("heading", { name: "Recent issues", exact: true })).toBeVisible();
  await expect(page.getByLabel("Workflow phase", { exact: true })).toBeVisible();
  await expect(page.getByLabel("Model", { exact: true })).toBeVisible();
  await expect(page.getByLabel("Route", { exact: true })).toBeVisible();
  await expect(
    page.getByRole("combobox", { name: "Attempt outcome", exact: true })
  ).toBeVisible();
  await expect(
    page.getByRole("combobox", { name: "Diagnosis", exact: true })
  ).toBeVisible();
  await expect(
    page.getByRole("link", { name: "Investigate", exact: true }).first()
  ).toHaveAttribute(
    "href",
    new RegExp(`^/admin/tenants/${TENANT_ID}/attempts/${ATTEMPT_ID}\\?return_to=`)
  );

  if (path === globalPath) {
    await expect(page.getByRole("combobox", { name: "Tenant", exact: true })).toBeVisible();
    await expect(page.locator('[data-analytics-workspace="global"]')).toBeVisible();
  } else {
    await expect(page.locator('[data-analytics-workspace="tenant"]')).toBeVisible();
    await expect(page.getByText("Tenant scope is fixed by this workspace", { exact: true })).toBeVisible();
    await expect(page.locator('select[name="filters[tenant]"]')).toHaveCount(0);
  }
}

async function verifyConversationExplorer(page, path, testInfo) {
  if (path !== `/admin/tenants/${TENANT_ID}/conversations`) return;

  await expect(page.locator("[data-conversation-explorer]")).toBeVisible();
  await expect(page.getByRole("heading", { name: "Conversation results", exact: true })).toBeVisible();
  await expect(page.getByRole("combobox", { name: "Outcome", exact: true })).toBeVisible();
  await expect(page.getByLabel("Minimum tokens", { exact: true })).toBeVisible();

  const viewport = page.viewportSize();
  const conversationRecord =
    viewport && viewport.width < 768
      ? page.locator(`article[data-conversation-id="${SESSION_ID}"]`)
      : page.locator(`tr[data-conversation-id="${SESSION_ID}"]`);

  await expect(conversationRecord).toBeVisible();

  const dimensions = await page.evaluate(() => {
    const clientWidth = document.documentElement.clientWidth;
    const overflowElements = [...document.querySelectorAll("body *")]
      .map((element) => {
        const bounds = element.getBoundingClientRect();

        return {
          tag: element.tagName.toLowerCase(),
          id: element.id,
          className: typeof element.className === "string" ? element.className : "",
          left: Math.round(bounds.left),
          right: Math.round(bounds.right),
          width: Math.round(bounds.width)
        };
      })
      .filter(({ left, right }) => left < -2 || right > clientWidth + 2)
      .slice(0, 10);

    return {
      clientWidth,
      scrollWidth: document.documentElement.scrollWidth,
      overflowElements
    };
  });

  expect(
    dimensions.scrollWidth - dimensions.clientWidth,
    JSON.stringify(dimensions.overflowElements)
  ).toBeLessThanOrEqual(2);

  if (["chromium", "phone"].includes(testInfo.project.name)) {
    await testInfo.attach(`conversation-explorer-${testInfo.project.name}`, {
      body: await page.screenshot({ fullPage: true }),
      contentType: "image/png"
    });
  }
}

async function verifyFailureDiagnosis(page, path) {
  const diagnosisPaths = new Set([
    "/admin",
    `/admin/tenants/${TENANT_ID}`,
    `/admin/tenants/${TENANT_ID}/conversations`,
    `/admin/tenants/${TENANT_ID}/conversations/${SESSION_ID}`,
    `/admin/tenants/${TENANT_ID}/turns/${TURN_ID}`,
    `/admin/tenants/${TENANT_ID}/attempts/${ATTEMPT_ID}`
  ]);

  if (!diagnosisPaths.has(path)) return;

  const diagnosis = page
    .locator(
      '[data-diagnosis-category="provider_timeout"][data-diagnosis-recovery="unrecovered"]:visible'
    )
    .first();

  await expect(diagnosis).toBeVisible();
  await expect(diagnosis.getByText("Advisory only", { exact: true })).toBeVisible();
  await expect(diagnosis.getByText("attempt.error_type", { exact: true })).toBeVisible();
  await expect(diagnosis.locator("a, button")).toHaveCount(0);
}

async function verifyAttemptInspector(page, path) {
  if (path !== `/admin/tenants/${TENANT_ID}/attempts/${ATTEMPT_ID}`) return;

  await expect(
    page.getByRole("heading", { name: "Outcome, route, retry, and timing", exact: true })
  ).toBeVisible();
  await expect(page.getByText("Safe request structure", { exact: true })).toBeVisible();
  await expect(page.getByText("Safe response structure", { exact: true })).toBeVisible();
  await expect(page.getByText("Raw safe metadata", { exact: true })).toBeVisible();
  await expect(page.getByText("Budget utilization", { exact: true })).toBeVisible();
  await expect(page.getByText("Reconciled", { exact: true }).first()).toBeVisible();
  await expect(page.getByText("Raw safe prompt evidence metadata", { exact: true })).toBeVisible();
  await expect(
    page.getByRole("heading", { name: "Provider request JSON", exact: true })
  ).toHaveCount(0);
  await expect(
    page.getByRole("heading", { name: "Provider output JSON", exact: true })
  ).toHaveCount(0);
  await expect(page.getByText("Exact backend request body", { exact: true })).toHaveCount(0);

  await page.getByRole("button", { name: /Copy system prompt evidence/i }).first().click();
  await expect(
    page.locator("span[data-copy-status-for]").filter({ hasText: "Copied safe evidence." }).first()
  ).toHaveText("Copied safe evidence.");
}

async function verifyTurnPromptPreview(page, path) {
  if (path !== `/admin/tenants/${TENANT_ID}/turns/${TURN_ID}`) return;

  await expect(
    page.getByRole("heading", { name: "Prompt, workflow, and structured evidence", exact: true })
  ).toBeVisible();
  await expect(page.getByRole("heading", { name: "Workflow timeline", exact: true })).toBeVisible();

  const timelineEvidence = page.getByLabel("Safe timeline evidence").first();
  await expect(timelineEvidence).toBeVisible();
  await expect(timelineEvidence).toContainText("Failure:");
  await expect(timelineEvidence).toContainText("provider_timeout");
  await expect(timelineEvidence).toContainText("Retry economics:");
  await expect(timelineEvidence).toContainText("route_fallback");

  await page.getByRole("button", { name: "Reveal system prompt preview" }).first().click();
  await expect(page.locator("[data-prompt-preview-state='deterministic_exact']").first()).toBeVisible();
  await expect(page.getByText("Owner prompt preview", { exact: true }).first()).toBeVisible();
  await expect(page.getByText("Deterministic exact", { exact: true }).first()).toBeVisible();

  await page.getByRole("button", { name: "Reveal user prompt preview" }).first().click();
  const redactedPreview = page.locator("[data-prompt-preview-state='redacted_preview']").first();
  await expect(redactedPreview).toBeVisible();
  await expect(page.getByText("Redacted preview", { exact: true }).first()).toBeVisible();
  await expect(redactedPreview).toContainText("[EMAIL]");
  await expect(redactedPreview).toContainText("[TOKEN]");
  await expect(page.locator("body")).not.toContainText("phase51@example.com");
  await expect(page.locator("body")).not.toContainText("aapv_wgt_phase51secret");
}

test("owner can traverse the Phase 51 admin baseline", async ({ page }, testInfo) => {
  test.setTimeout(90_000);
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
    await verifyTenantWorkspace(page, path);
    await verifyOperationsOverview(page, path, testInfo);
    await verifyTenantOverview(page, path);
    await verifyAnalytics(page, path);
    await verifyConversationExplorer(page, path, testInfo);
    await verifyFailureDiagnosis(page, path);
    await verifyAttemptInspector(page, path);
    await verifyTurnPromptPreview(page, path);

    const overflow = await measureDocumentOverflow(page, path);
    if (overflow.overflow > 2) documentOverflows.push(overflow);
  }

  testInfo.annotations.push({
    type: "known-document-overflow",
    description: JSON.stringify(documentOverflows)
  });

  const viewport = page.viewportSize();
  if (viewport && viewport.width < 1024) {
    const tenantRoot = `/admin/tenants/${TENANT_ID}`;
    await page.goto(tenantRoot, { waitUntil: "domcontentloaded" });
    await page
      .getByLabel("Workspace section", { exact: true })
      .selectOption(`${tenantRoot}/llm-operations`);
    await expect(page).toHaveURL(`${tenantRoot}/llm-operations`);
  }

  expect(browserErrors, browserErrors.join("\n")).toEqual([]);
  expect(failedRequests, failedRequests.join("\n")).toEqual([]);
  expect(failedResponses, failedResponses.join("\n")).toEqual([]);
});
