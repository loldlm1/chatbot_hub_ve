import { expect, test, type Page, type Route } from "@playwright/test";

const LIVE_STAGING = process.env.WIDGET_LIVE_RETRY_QA === "true";
const WIDGET_TENANT_PUBLIC_ID = process.env.WIDGET_TENANT_PUBLIC_ID || "";
const WIDGET_TOKEN = process.env.WIDGET_TOKEN || "";
const WIDGET_ORIGIN = process.env.WIDGET_ORIGIN || "";
const WIDGET_TEST_PROMPT =
  process.env.WIDGET_TEST_PROMPT || "Necesito una recomendacion breve de un producto disponible.";

const LOCAL_TENANT_PUBLIC_ID = "ten_retry_state_smoke";
const SESSION_ID = "chat_sess_retry_state_smoke";
const TURN_ID = "chat_turn_retry_state_smoke";
const NOW = "2026-06-06T12:00:00Z";

const widgetConfig = () => ({
  config: {
    enabled: true,
    primary_color: "#0F8FA3",
    launcher_label: "Asistente IA",
    welcome_message: "Hola, soy el asistente IA de la tienda.",
    input_placeholder: "Pregunta por productos...",
    position: "bottom_right",
    suggested_prompts: []
  }
});

const sessionPayload = (completed: boolean) => ({
  session: {
    id: SESSION_ID,
    status: "active",
    origin: "http://store.example.test",
    metadata: {},
    last_seen_at: NOW,
    expires_at: "2026-06-13T12:00:00Z"
  },
  messages: completed
    ? [
        {
          role: "user",
          sequence: 1,
          content_redacted: "Consulta de prueba.",
          metadata: {},
          inserted_at: NOW
        },
        {
          role: "assistant",
          sequence: 2,
          content_redacted: "La respuesta recuperada esta lista.",
          metadata: {},
          inserted_at: NOW
        }
      ]
    : [],
  turns: completed
    ? [
        {
          id: TURN_ID,
          status: "completed",
          public_status: "completed",
          retry_count: 1,
          user_sequence: 1,
          assistant_sequence: 2,
          inserted_at: NOW,
          completed_at: NOW
        }
      ]
    : []
});

const failedSse = () =>
  [
    `event: message_started\ndata: ${JSON.stringify({
      status: "started",
      turn: { id: TURN_ID }
    })}`,
    `event: error\ndata: ${JSON.stringify({
      turn: { id: TURN_ID, status: "failed", public_status: "failed" },
      error: {
        code: "assistant_unavailable",
        message: "Synthetic retry-state failure"
      }
    })}`,
    ""
  ].join("\n\n");

const completedSse = () =>
  [
    `event: message_started\ndata: ${JSON.stringify({
      status: "started",
      turn: { id: TURN_ID }
    })}`,
    `event: completed\ndata: ${JSON.stringify({
      turn: { id: TURN_ID, status: "completed", public_status: "completed" },
      assistant_response: {
        role: "assistant",
        content_redacted: "La respuesta reintentada esta lista.",
        inserted_at: NOW,
        metadata: {}
      },
      grounding: {}
    })}`,
    ""
  ].join("\n\n");

async function fulfillJson(route: Route, body: unknown, status = 200) {
  await route.fulfill({
    status,
    contentType: "application/json",
    body: JSON.stringify(body)
  });
}

async function initializeMockWidget(page: Page, recoverFromSnapshot: () => boolean) {
  const hubOrigin = new URL("/", test.info().project.use.baseURL as string).origin;

  await page.route(`${hubOrigin}/api/v1/widget/config**`, (route) =>
    fulfillJson(route, widgetConfig())
  );

  await page.route(`${hubOrigin}/api/v1/widget/sessions`, (route) =>
    fulfillJson(route, sessionPayload(false), 201)
  );

  await page.route(`${hubOrigin}/api/v1/widget/sessions/${SESSION_ID}**`, (route) =>
    fulfillJson(route, sessionPayload(recoverFromSnapshot()))
  );

  await page.route(`${hubOrigin}/api/v1/widget/sessions/${SESSION_ID}/turns/stream`, async (route) => {
    await route.fulfill({
      status: 200,
      contentType: "text/event-stream",
      body: failedSse()
    });
  });

  await page.route(
    `${hubOrigin}/api/v1/widget/sessions/${SESSION_ID}/turns/${TURN_ID}/retry/stream`,
    async (route) => {
      await route.fulfill({
        status: 200,
        contentType: "text/event-stream",
        body: completedSse()
      });
    }
  );

  await page.goto(`/widget/v1/frame?tenant_public_id=${LOCAL_TENANT_PUBLIC_ID}`, {
    waitUntil: "domcontentloaded"
  });

  await page.evaluate(
    ({ tenantPublicId }) => {
      window.postMessage(
        {
          type: "chv:init",
          tenantPublicId,
          widgetToken: "chv_wgt_mock_retry_state",
          parentUrl: "http://store.example.test/products/test",
          pageTitle: "Synthetic product",
          parentViewport: { width: 1366, height: 900, layout: "desktop", canHover: true },
          frameVisible: true
        },
        window.location.origin
      );
    },
    { tenantPublicId: LOCAL_TENANT_PUBLIC_ID }
  );

  await expect(page.locator(".chv-launcher")).toBeVisible();
  await page.locator(".chv-launcher").click();
  await expect(page.locator(".chv-panel")).toBeVisible();
  await page.locator("#chv-message-input").fill("Consulta de prueba.");
  await page.locator(".chv-send").click();

  const assistant = page.locator(".chv-message--assistant").last();
  await expect(assistant.locator("[data-action='retry-turn']")).toBeVisible();
  return assistant;
}

test("completed snapshot replaces a failed retry state", async ({ page }) => {
  test.skip(LIVE_STAGING, "mocked local scenario is not run during live staging QA");

  let recovered = false;
  const assistant = await initializeMockWidget(page, () => recovered);

  recovered = true;
  await page.evaluate(() => {
    window.postMessage({ type: "chv:visibility", visible: false }, window.location.origin);
    window.postMessage({ type: "chv:visibility", visible: true }, window.location.origin);
  });

  await expect(assistant).toContainText("La respuesta recuperada esta lista.");
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
});

test("completed retry SSE clears a failed retry state", async ({ page }) => {
  test.skip(LIVE_STAGING, "mocked local scenario is not run during live staging QA");

  const assistant = await initializeMockWidget(page, () => false);
  await assistant.locator("[data-action='retry-turn']").click();

  await expect(assistant).toContainText("La respuesta reintentada esta lista.");
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
});

test("opt-in staging workflow finishes without a retry CTA", async ({ page }) => {
  test.skip(!LIVE_STAGING, "set WIDGET_LIVE_RETRY_QA=true for the one-message staging smoke");
  test.skip(
    !WIDGET_TENANT_PUBLIC_ID || !WIDGET_TOKEN || !WIDGET_ORIGIN,
    "set WIDGET_TENANT_PUBLIC_ID, WIDGET_TOKEN, and WIDGET_ORIGIN"
  );
  test.setTimeout(120_000);

  await page.goto(WIDGET_ORIGIN, { waitUntil: "domcontentloaded" });

  const embed = page.locator('script[src*="/widget/v1/embed.js"]');
  await expect(embed).toHaveCount(1);

  const credentialsMatch = await embed.evaluate(
    (element, expected) => ({
      tenant:
        element.getAttribute("data-tenant-public-id") === expected.tenantPublicId,
      token: element.getAttribute("data-widget-token") === expected.widgetToken
    }),
    {
      tenantPublicId: WIDGET_TENANT_PUBLIC_ID,
      widgetToken: WIDGET_TOKEN
    }
  );
  expect(credentialsMatch.tenant, "storefront tenant matches the requested staging tenant").toBe(true);
  expect(credentialsMatch.token, "storefront token matches the supplied staging token").toBe(true);

  const frame = page.frameLocator('iframe[src*="/widget/v1/frame"]');
  await expect(frame.locator(".chv-launcher")).toBeVisible();
  await frame.locator(".chv-launcher").click();
  await expect(frame.locator(".chv-panel")).toBeVisible();

  const assistantCount = await frame.locator(".chv-message--assistant").count();
  await frame.locator("#chv-message-input").fill(WIDGET_TEST_PROMPT);
  await frame.locator(".chv-send").click();

  const assistant = frame.locator(".chv-message--assistant").nth(assistantCount);
  await expect(assistant).toBeVisible({ timeout: 90_000 });
  await expect(frame.locator("#chv-message-input")).toBeEnabled({ timeout: 90_000 });
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
});
