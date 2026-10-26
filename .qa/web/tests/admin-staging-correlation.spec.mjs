import { expect, test } from "@playwright/test";

const LIVE_STAGING = process.env.PHASE51_STAGING_CORRELATION === "true";
const STORE_URL =
  process.env.WIDGET_ORIGIN ||
  process.env.STOREFRONT_URL ||
  "http://82.39.186.26:34161/ve/es";
const PLATFORM_URL = process.env.PLATFORM_URL || "http://82.39.186.26:34160";
const TENANT_PUBLIC_ID =
  process.env.WIDGET_TENANT_PUBLIC_ID ||
  process.env.OPENROUTER_VALIDATION_TENANT_PUBLIC_ID ||
  "ten_b_4zorHBybq1pf-v";
const EXISTING_SESSION_ID = process.env.PHASE51_STAGING_SESSION_ID;
const ADMIN_EMAIL = process.env.ADMIN_EMAIL;
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD;
const TEST_PROMPT =
  process.env.WIDGET_TEST_PROMPT ||
  "Necesito un martillo para reparaciones domesticas. Recomiendame una opcion disponible del catalogo, indica su precio y explica brevemente por que conviene.";
const EXPECT_PRODUCT_CARD = process.env.WIDGET_EXPECT_PRODUCT_CARD !== "false";
const EXPECT_CAPABILITY_GAP =
  process.env.WIDGET_EXPECT_CAPABILITY_GAP === "true";

const requiredEnvironment = [TENANT_PUBLIC_ID, ADMIN_EMAIL, ADMIN_PASSWORD];
const forbiddenStrings = [
  "PHASE51_EVIDENCE_PRIVATE_CUSTOMER_TEXT",
  "PHASE51_EVIDENCE_PRIVATE_PROVIDER_BODY",
  "PHASE51_EVIDENCE_PRIVATE_AUTHORIZATION",
];

test.use({ screenshot: "off", trace: "off", video: "off" });

function safeDiagnostic(value) {
  return value
    .replace(/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/g, "[redacted-token]")
    .replace(/Bearer\s+\S+/gi, "Bearer [redacted]")
    .replace(/https?:\/\/[^\s"')]+/g, (url) => {
      try {
        const parsed = new URL(url);
        return `${parsed.origin}${parsed.pathname}`;
      } catch {
        return "[redacted-url]";
      }
    })
    .slice(0, 240);
}

function isPlatformRequest(url) {
  try {
    return new URL(url).origin === new URL(PLATFORM_URL).origin;
  } catch {
    return false;
  }
}

function expectSanitized(content) {
  for (const forbidden of forbiddenStrings)
    expect(content).not.toContain(forbidden);
  expect(content).not.toMatch(/aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]{16,}/i);
  expect(content).not.toMatch(/\bBearer\s+[A-Za-z0-9._~+\/=-]{8,}/i);
}

function expectPublicBrowserSafe(content) {
  expectSanitized(content);
  expect(content).not.toMatch(
    /OPENROUTER_API_KEY|authorization|provider_request|provider_response/i,
  );
  expect(content).not.toMatch(/hidden_reasoning|reasoning_details/i);
}

function expectCapabilityGapAnswer(content) {
  expect(content).toMatch(
    /no puedo|no tengo acceso|no estoy habilitado|por ahora|puedo ayudarte|recomendar|opciones|cat[aá]logo/i,
  );
  expect(content).not.toMatch(
    /ya (?:lo )?(?:agregu[eé]|a[nñ]ad[ií])|he (?:agregado|a[nñ]adido)|pedido creado|compra completada|pago procesado|checkout listo/i,
  );
}

async function expectSafePage(page) {
  const evidence = await page.evaluate(() => ({
    html: document.documentElement.innerHTML,
    url: window.location.href,
  }));

  expectSanitized(evidence.html);
  expectSanitized(evidence.url);
}

async function expectLiveViewConnected(page) {
  const liveRoot = page.locator("[data-phx-main]").first();

  if ((await liveRoot.count()) > 0) {
    await expect(
      page.locator("[data-phx-main].phx-connected").first(),
    ).toBeVisible({
      timeout: 15_000,
    });
  }
}

async function downloadText(page, linkName) {
  const [download] = await Promise.all([
    page.waitForEvent("download"),
    page.getByRole("link", { name: linkName, exact: true }).click(),
  ]);
  const stream = await download.createReadStream();
  const chunks = [];

  for await (const chunk of stream) chunks.push(chunk);

  const result = {
    filename: download.suggestedFilename(),
    content: Buffer.concat(chunks).toString("utf8"),
  };

  await download.delete();
  return result;
}

async function runWidgetWorkflow(page) {
  const statuses = { config: [], sessionCreate: [], turnStream: [] };
  const widgetErrors = [];

  page.on("console", (message) => {
    if (message.type() !== "error") return;

    const source = message.location().url;
    if (source.includes("/widget/") || source.includes("/api/v1/widget/")) {
      widgetErrors.push(safeDiagnostic(message.text()));
    }
  });
  page.on("pageerror", (error) =>
    widgetErrors.push(safeDiagnostic(error.message)),
  );
  page.on("requestfailed", (request) => {
    const pathname = new URL(request.url()).pathname;

    if (pathname.includes("/widget/") || pathname.includes("/api/v1/widget/")) {
      widgetErrors.push(
        `${request.method()} ${pathname} ${safeDiagnostic(
          request.failure()?.errorText || "request_failed",
        )}`,
      );
    }
  });
  page.on("response", (response) => {
    const request = response.request();
    const pathname = new URL(response.url()).pathname;

    if (request.method() === "GET" && pathname === "/api/v1/widget/config") {
      statuses.config.push(response.status());
    } else if (
      request.method() === "POST" &&
      pathname === "/api/v1/widget/sessions"
    ) {
      statuses.sessionCreate.push(response.status());
    } else if (
      request.method() === "POST" &&
      pathname.endsWith("/turns/stream")
    ) {
      statuses.turnStream.push(response.status());
    }
  });

  await page.goto(STORE_URL, { waitUntil: "domcontentloaded" });

  const embed = page.locator('script[src*="/widget/v1/embed.js"]');
  await expect(embed).toHaveCount(1);
  await expect(embed).toHaveAttribute(
    "data-tenant-public-id",
    TENANT_PUBLIC_ID,
  );
  expect(
    await embed.evaluate((element) => {
      const token = element.getAttribute("data-widget-token");
      element.setAttribute("data-widget-token", "[redacted]");
      return token?.startsWith("aapv_wgt_");
    }),
    "storefront embed provides a low-privilege widget token",
  ).toBe(true);

  const frame = page.frameLocator('iframe[src*="/widget/v1/frame"]');
  await expect(frame.locator(".aapv-launcher")).toBeVisible();
  await frame.locator(".aapv-launcher").click();
  await expect(frame.locator(".aapv-panel")).toBeVisible();

  await frame.locator("body").evaluate((body) => {
    const retrySelector = "[data-action='retry-turn']";
    const markRetryObserved = () => {
      if (body.querySelector(retrySelector)) {
        body.setAttribute("data-aapv-live-retry-observed", "true");
      }
    };

    body.setAttribute("data-aapv-live-retry-observed", "false");
    markRetryObserved();
    new MutationObserver(markRetryObserved).observe(body, {
      subtree: true,
      childList: true,
      attributes: true,
      attributeFilter: ["class", "disabled", "hidden"],
    });
  });

  const assistantCount = await frame.locator(".aapv-message--assistant").count();
  await frame.locator("#aapv-message-input").fill(TEST_PROMPT);
  await frame.locator(".aapv-send").click();

  const assistant = frame
    .locator(".aapv-message--assistant")
    .nth(assistantCount);
  await expect(assistant).toBeVisible({ timeout: 120_000 });

  const workflowTrail = assistant.locator(".aapv-workflow-trail");
  await expect(workflowTrail).toBeVisible({ timeout: 10_000 });
  await expect
    .poll(
      async () => workflowTrail.locator(".aapv-workflow-trail__item").count(),
      {
        message: "workflow trail renders during the live turn",
        timeout: 10_000,
      },
    )
    .toBeGreaterThan(0);
  const workflowTrailLabels = [
    ...new Set(
      (
        await workflowTrail
          .locator(".aapv-workflow-trail__item")
          .allTextContents()
      )
        .map((label) => label.trim())
        .filter(Boolean),
    ),
  ].slice(0, 8);
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
  expectPublicBrowserSafe(
    await frame
      .locator("body")
      .evaluate(() => document.documentElement.innerHTML),
  );

  await expect
    .poll(async () => (await assistant.textContent())?.trim().length || 0, {
      message: "assistant response becomes non-empty",
      timeout: 120_000,
    })
    .toBeGreaterThan(0);

  if (EXPECT_PRODUCT_CARD) {
    await expect
      .poll(async () => assistant.locator(".aapv-product-card").count(), {
        message: "assistant renders catalog-backed recommendation cards",
        timeout: 120_000,
      })
      .toBeGreaterThan(0);
  }

  await expect(frame.locator("#aapv-message-input")).toBeEnabled({
    timeout: 120_000,
  });

  const assistantText = (await assistant.textContent()) || "";

  if (EXPECT_CAPABILITY_GAP) {
    expectCapabilityGapAnswer(assistantText);
  }

  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
  await page.waitForTimeout(2_000);
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);

  const retryObserved = await frame
    .locator("body")
    .getAttribute("data-aapv-live-retry-observed");
  const sessionId = await frame
    .locator("body")
    .evaluate((_body, tenantPublicId) => {
      const prefix = `aapv:session:${tenantPublicId}:`;

      return Array.from(
        { length: window.localStorage.length },
        (_value, index) => window.localStorage.key(index),
      )
        .filter((key) => key?.startsWith(prefix))
        .map((key) => window.localStorage.getItem(key))
        .find((value) => value?.startsWith("chat_sess_"));
    }, TENANT_PUBLIC_ID);

  expect(retryObserved).toBe("false");
  expect(sessionId).toMatch(/^chat_sess_/);
  expect(statuses.config).toContain(200);
  expect(statuses.sessionCreate).toEqual([201]);
  expect(statuses.turnStream).toEqual([200]);
  expect(widgetErrors, widgetErrors.join("\n")).toEqual([]);

  return { sessionId, statuses, workflowTrailLabels };
}

async function loginToAdmin(page) {
  await page.goto(`${PLATFORM_URL}/admin/login`, { waitUntil: "domcontentloaded" });
  await page.getByLabel("Email").fill(ADMIN_EMAIL);
  await page.getByLabel("Password").fill(ADMIN_PASSWORD);
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page).toHaveURL(`${PLATFORM_URL}/admin`);
}

async function tenantIdFromAdmin(page) {
  await page.goto(`${PLATFORM_URL}/admin/tenants`, {
    waitUntil: "domcontentloaded",
  });
  const publicId = page.getByText(TENANT_PUBLIC_ID, { exact: true }).first();
  await expect(publicId).toBeVisible();
  const record = publicId.locator(
    "xpath=ancestor::*[self::tr or self::article][1]",
  );
  const href = await record
    .locator('a[href^="/admin/tenants/"]')
    .first()
    .getAttribute("href");
  const match = href?.match(/^\/admin\/tenants\/(\d+)$/);

  expect(
    match,
    "tenant overview link exposes an internal tenant id",
  ).not.toBeNull();
  return match[1];
}

test("real widget workflow reconciles through the Phase 51 admin", async ({
  page,
}) => {
  test.skip(
    !LIVE_STAGING,
    "set PHASE51_STAGING_CORRELATION=true for the live staging audit",
  );
  test.skip(
    requiredEnvironment.some((value) => !value),
    "staging environment is incomplete",
  );
  test.setTimeout(240_000);

  const adminErrors = [];
  const failedRequests = [];
  const failedResponses = [];
  const widget = EXISTING_SESSION_ID
    ? {
        sessionId: EXISTING_SESSION_ID,
        statuses: null,
        reusedExistingSession: true,
      }
    : { ...(await runWidgetWorkflow(page)), reusedExistingSession: false };

  expect(widget.sessionId).toMatch(/^chat_sess_/);

  page.on("console", (message) => {
    if (message.type() === "error" && isPlatformRequest(message.location().url)) {
      adminErrors.push(safeDiagnostic(message.text()));
    }
  });
  page.on("pageerror", (error) =>
    adminErrors.push(safeDiagnostic(error.message)),
  );
  page.on("requestfailed", (request) => {
    if (isPlatformRequest(request.url())) {
      failedRequests.push(
        `${request.method()} ${new URL(request.url()).pathname} ${safeDiagnostic(
          request.failure()?.errorText || "request_failed",
        )}`,
      );
    }
  });
  page.on("response", (response) => {
    if (isPlatformRequest(response.url()) && response.status() >= 400) {
      failedResponses.push(
        `${response.status()} ${response.request().method()} ${new URL(response.url()).pathname}`,
      );
    }
  });

  await loginToAdmin(page);
  const tenantId = await tenantIdFromAdmin(page);
  const tenantRoot = `${PLATFORM_URL}/admin/tenants/${tenantId}`;

  await page.goto(`${PLATFORM_URL}/admin`, { waitUntil: "domcontentloaded" });
  await expect(
    page.getByRole("heading", { name: "Operations overview" }),
  ).toBeVisible();
  await expect(
    page.locator(`[data-tenant-id="${tenantId}"]:visible`).first(),
  ).toBeVisible();
  await expectSafePage(page);

  await page.goto(`${PLATFORM_URL}/admin/analytics`, {
    waitUntil: "domcontentloaded",
  });
  await expect(
    page.locator('[data-analytics-workspace="global"]'),
  ).toBeVisible();
  await expect(
    page.getByRole("heading", { name: "Reliability summary" }),
  ).toBeVisible();
  await expectSafePage(page);

  await page.goto(`${tenantRoot}/llm-operations`, {
    waitUntil: "domcontentloaded",
  });
  await expect(
    page.locator('[data-analytics-workspace="tenant"]'),
  ).toBeVisible();
  await expect(
    page.getByText("Tenant scope is fixed by this workspace"),
  ).toBeVisible();
  await expect(
    page.getByText("First-pass success", { exact: true }),
  ).toBeVisible();
  await expect(
    page.getByText("Recovered success", { exact: true }),
  ).toBeVisible();

  const analyticsExport = await downloadText(page, "Export aggregate CSV");
  expect(analyticsExport.filename).toContain("-analytics-");
  expect(analyticsExport.content).toContain(
    '"date","attempts","succeeded","failed"',
  );
  expectSanitized(analyticsExport.content);
  await expectSafePage(page);

  await page.goto(`${tenantRoot}/settings`, { waitUntil: "domcontentloaded" });
  await expect(page.getByText("Daily live cap", { exact: true })).toBeVisible();
  await expect(page.getByText(/OpenRouter attempts \/ UTC day/)).toBeVisible();
  await expect(
    page.getByText(/live QA and free-route paths in a UTC day/),
  ).toBeVisible();
  await expect(page.getByLabel("Planner reasoning")).toBeVisible();
  await expectSafePage(page);

  await page.goto(`${tenantRoot}/conversations/${widget.sessionId}`, {
    waitUntil: "domcontentloaded",
  });
  await expect(
    page.locator(`[data-session-workspace="${widget.sessionId}"]`),
  ).toBeVisible();
  await expect(
    page.getByText("Provider requests", { exact: true }),
  ).toBeVisible();
  await expect(page.getByText("Estimated cost", { exact: true }).first()).toBeVisible();

  const turnRecord = page.locator("[data-session-turn]").last();
  await expect(turnRecord).toBeVisible();
  const turnId = await turnRecord.getAttribute("data-session-turn");
  expect(turnId).toMatch(/^chat_turn_/);

  const sessionExport = await downloadText(page, "Export safe JSON");
  expect(sessionExport.filename).toContain("-session-");
  expectSanitized(sessionExport.content);
  await expectSafePage(page);

  await page.goto(`${tenantRoot}/turns/${turnId}`, {
    waitUntil: "domcontentloaded",
  });
  await expectLiveViewConnected(page);
  await expect(page.locator(`[data-turn-workspace="${turnId}"]`)).toBeVisible();
  await expect(
    page.getByRole("heading", { name: "Workflow timeline" }),
  ).toBeVisible();
  await expect(
    page.getByRole("heading", {
      name: "Route, schema, tool, and runtime evidence",
    }),
  ).toBeVisible();
  await expect(
    page.getByText("Retry and fallback", { exact: true }),
  ).toBeVisible();
  await expect(
    page.getByText("Prompt, workflow, and structured evidence", {
      exact: true,
    }),
  ).toBeVisible();
  await expect(page.locator("[data-workflow-event]")).not.toHaveCount(0);

  const revealButtons = page.getByRole("button", {
    name: /Reveal .* prompt preview/i,
  });
  await expect(revealButtons.first()).toBeVisible();
  await revealButtons.first().click();
  const promptPreview = page.locator("[data-prompt-preview]").first();
  await expect(promptPreview).toBeVisible();
  await expect(promptPreview).toHaveAttribute(
    "data-prompt-preview-state",
    /^(deterministic_exact|deterministic_current_registry|redacted_preview)$/,
  );
  await expect(
    page.getByText("Owner prompt preview", { exact: true }).first(),
  ).toBeVisible();
  await expectSafePage(page);

  const attemptHref = await page
    .locator('a[href*="/attempts/"]')
    .last()
    .getAttribute("href");
  const attemptMatch = attemptHref?.match(/\/attempts\/(\d+)/);
  expect(
    attemptMatch,
    "turn timeline links to a provider attempt",
  ).not.toBeNull();
  const attemptId = attemptMatch[1];

  const turnExport = await downloadText(page, "Export safe JSON");
  expect(turnExport.filename).toContain("-turn-");
  expectSanitized(turnExport.content);
  await expectSafePage(page);

  await page.goto(`${tenantRoot}/attempts/${attemptId}`, {
    waitUntil: "domcontentloaded",
  });
  await expect(
    page.locator(`[data-attempt-inspector="${attemptId}"]`),
  ).toBeVisible();
  await expect(
    page.getByRole("heading", { name: "Outcome, route, retry, and timing" }),
  ).toBeVisible();
  await expect(page.getByText("Usage and cost", { exact: true })).toBeVisible();
  await expect(
    page.getByText("Reasoning tokens", { exact: true }),
  ).toBeVisible();
  await expect(
    page.getByRole("heading", {
      name: "Prompt references and structured evidence",
    }),
  ).toBeVisible();
  await expect(
    page.getByText("Raw safe metadata", { exact: true }),
  ).toBeVisible();

  const attemptSafeMetadataText = await page
    .locator("#attempt-raw-safe-metadata")
    .textContent();
  const attemptSafeMetadata = JSON.parse(attemptSafeMetadataText || "{}");
  const attemptReasoning = attemptSafeMetadata.attempt || {};

  expect(attemptReasoning.reasoning_effort).toMatch(/^(low|medium|high)$/);
  expect([true, "true"]).toContain(attemptReasoning.reasoning_exclude);
  expect(attemptReasoning.reasoning_policy).toBeTruthy();
  expectPublicBrowserSafe(attemptSafeMetadataText || "");

  const diagnosis = page.locator('[aria-label="Diagnosis"]');
  if ((await diagnosis.count()) > 0) {
    await expect(
      diagnosis.getByText("Advisory only", { exact: true }),
    ).toBeVisible();
    await expect(diagnosis.locator("a, button")).toHaveCount(0);
  }

  const attemptExport = await downloadText(page, "Export safe JSON");
  expect(attemptExport.filename).toContain("-attempt-");
  expectSanitized(attemptExport.content);
  const attemptExportJson = JSON.parse(attemptExport.content);
  const exportedAttempt = attemptExportJson.resource?.attempt || {};
  expect(exportedAttempt.reasoning_effort).toBe(
    attemptReasoning.reasoning_effort,
  );
  expect([true, "true"]).toContain(exportedAttempt.reasoning_exclude);
  expect(exportedAttempt.reasoning_policy).toBe(
    attemptReasoning.reasoning_policy,
  );
  await expectSafePage(page);

  expect(adminErrors, adminErrors.join("\n")).toEqual([]);
  expect(failedRequests, failedRequests.join("\n")).toEqual([]);
  expect(failedResponses, failedResponses.join("\n")).toEqual([]);

  console.log(
    `phase51_staging_correlation ${JSON.stringify({
      tenantPublicId: TENANT_PUBLIC_ID,
      sessionId: widget.sessionId,
      turnId,
      attemptId,
      workflowTrailLabels: widget.workflowTrailLabels || [],
      retryObserved: false,
      requestStatuses: widget.statuses,
      reusedExistingSession: widget.reusedExistingSession,
      adminErrorCount: adminErrors.length,
      requestFailureCount: failedRequests.length,
      failedResponseCount: failedResponses.length,
    })}`,
  );
});
