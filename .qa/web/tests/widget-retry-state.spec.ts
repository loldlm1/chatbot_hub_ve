import { expect, test, type Page, type Route } from "@playwright/test";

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
    origin: "https://store.example.test",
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

const cancelledSessionPayload = () => ({
  session: {
    id: SESSION_ID,
    status: "active",
    origin: "https://store.example.test",
    metadata: {},
    last_seen_at: NOW,
    expires_at: "2026-06-13T12:00:00Z"
  },
  messages: [
    {
      role: "user",
      sequence: 1,
      content_redacted: "Consulta cancelada.",
      metadata: {},
      inserted_at: NOW
    }
  ],
  turns: [
    {
      id: TURN_ID,
      status: "cancelled",
      public_status: "cancelled",
      retry_count: 0,
      user_sequence: 1,
      assistant_sequence: null,
      inserted_at: NOW,
      completed_at: NOW
    }
  ]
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

async function initializeMockWidget(
  page: Page,
  recoverFromSnapshot: () => boolean,
  snapshotGate?: () => Promise<void>
) {
  const platformOrigin = new URL("/", test.info().project.use.baseURL as string).origin;

  await page.route(`${platformOrigin}/api/v1/widget/config**`, (route) =>
    fulfillJson(route, widgetConfig())
  );

  await page.route(`${platformOrigin}/api/v1/widget/sessions`, (route) =>
    fulfillJson(route, sessionPayload(false), 201)
  );

  await page.route(`${platformOrigin}/api/v1/widget/sessions/${SESSION_ID}**`, async (route) => {
    await snapshotGate?.();
    await fulfillJson(route, sessionPayload(recoverFromSnapshot())).catch(() => {
      // The widget intentionally aborts stale snapshot requests when a retry starts.
    });
  });

  await page.route(`${platformOrigin}/api/v1/widget/sessions/${SESSION_ID}/turns/stream`, async (route) => {
    await route.fulfill({
      status: 200,
      contentType: "text/event-stream",
      body: failedSse()
    });
  });

  await page.route(
    `${platformOrigin}/api/v1/widget/sessions/${SESSION_ID}/turns/${TURN_ID}/retry/stream`,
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
          type: "aapv:init",
          tenantPublicId,
          widgetToken: "aapv_wgt_mock_retry_state",
          parentUrl: "https://store.example.test/products/test",
          pageTitle: "Synthetic product",
          parentViewport: { width: 1366, height: 900, layout: "desktop", canHover: true },
          frameVisible: true
        },
        window.location.origin
      );
    },
    { tenantPublicId: LOCAL_TENANT_PUBLIC_ID }
  );

  await expect(page.locator(".aapv-launcher")).toBeVisible();
  await page.locator(".aapv-launcher").click();
  await expect(page.locator(".aapv-panel")).toBeVisible();
  await page.locator("#aapv-message-input").fill("Consulta de prueba.");
  await page.locator(".aapv-send").click();

  const assistant = page.locator(".aapv-message--assistant").last();
  await expect(assistant.locator("[data-action='retry-turn']")).toBeVisible();
  return assistant;
}

test("completed snapshot replaces a failed retry state", async ({ page }) => {
  let recovered = false;
  const assistant = await initializeMockWidget(page, () => recovered);

  recovered = true;
  await page.evaluate(() => {
    window.postMessage({ type: "aapv:visibility", visible: false }, window.location.origin);
    window.postMessage({ type: "aapv:visibility", visible: true }, window.location.origin);
  });

  await expect(assistant).toContainText("La respuesta recuperada esta lista.");
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
});

test("completed retry SSE clears a failed retry state", async ({ page }) => {
  const assistant = await initializeMockWidget(page, () => false);
  await assistant.locator("[data-action='retry-turn']").click();

  await expect(assistant).toContainText("La respuesta reintentada esta lista.");
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
});

test("cancelled snapshot exposes retry only after terminal cancellation", async ({ page }) => {
  const platformOrigin = new URL("/", test.info().project.use.baseURL as string).origin;

  await page.route(`${platformOrigin}/api/v1/widget/config**`, (route) =>
    fulfillJson(route, widgetConfig())
  );

  await page.route(`${platformOrigin}/api/v1/widget/sessions/${SESSION_ID}**`, (route) =>
    fulfillJson(route, cancelledSessionPayload())
  );

  await page.goto(`/widget/v1/frame?tenant_public_id=${LOCAL_TENANT_PUBLIC_ID}`, {
    waitUntil: "domcontentloaded"
  });

  await page.evaluate(
    ({ tenantPublicId, sessionId }) => {
      window.localStorage.setItem(
        `aapv:session:${tenantPublicId}:${window.location.origin}`,
        sessionId
      );
    },
    { tenantPublicId: LOCAL_TENANT_PUBLIC_ID, sessionId: SESSION_ID }
  );

  await page.evaluate(
    ({ tenantPublicId }) => {
      window.postMessage(
        {
          type: "aapv:init",
          tenantPublicId,
          widgetToken: "aapv_wgt_mock_cancelled_state",
          parentUrl: "https://store.example.test/products/test",
          pageTitle: "Synthetic product",
          parentViewport: { width: 1366, height: 900, layout: "desktop", canHover: true },
          frameVisible: true
        },
        window.location.origin
      );
    },
    { tenantPublicId: LOCAL_TENANT_PUBLIC_ID }
  );

  await expect(page.locator(".aapv-launcher")).toBeVisible();
  await page.locator(".aapv-launcher").click();

  const assistant = page.locator(".aapv-message--assistant").last();
  await expect(assistant).toContainText("Respuesta detenida.");
  await expect(assistant.locator("[data-action='retry-turn']")).toBeVisible();
  await expect(page.locator("[data-action='cancel']")).toHaveCount(0);
});

test("a delayed failed snapshot cannot overwrite a completed retry", async ({ page }) => {
  let releaseSnapshot = () => {};
  let markSnapshotStarted = () => {};
  const snapshotStarted = new Promise<void>((resolve) => {
    markSnapshotStarted = resolve;
  });
  const snapshotRelease = new Promise<void>((resolve) => {
    releaseSnapshot = resolve;
  });

  const assistant = await initializeMockWidget(
    page,
    () => false,
    async () => {
      markSnapshotStarted();
      await snapshotRelease;
    }
  );

  await page.evaluate(() => {
    window.postMessage({ type: "aapv:visibility", visible: false }, window.location.origin);
    window.postMessage({ type: "aapv:visibility", visible: true }, window.location.origin);
  });
  await snapshotStarted;

  await assistant.locator("[data-action='retry-turn']").click();
  await expect(assistant).toContainText("La respuesta reintentada esta lista.");
  releaseSnapshot();

  await page.waitForTimeout(500);
  await expect(assistant).toContainText("La respuesta reintentada esta lista.");
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
});

test("a non-parent window cannot initialize or rebind the widget", async ({ page }) => {
  const platformOrigin = new URL("/", test.info().project.use.baseURL as string).origin;

  await page.route(`${platformOrigin}/api/v1/widget/config**`, (route) =>
    fulfillJson(route, widgetConfig())
  );
  await page.goto(`/widget/v1/frame?tenant_public_id=${LOCAL_TENANT_PUBLIC_ID}`, {
    waitUntil: "domcontentloaded"
  });

  const [popup] = await Promise.all([
    page.waitForEvent("popup"),
    page.evaluate(() => window.open("about:blank"))
  ]);

  await popup.evaluate((tenantPublicId) => {
    window.opener?.postMessage(
      {
        type: "aapv:init",
        tenantPublicId,
        widgetToken: "aapv_wgt_attacker",
        parentViewport: { width: 1366, height: 900, layout: "desktop", canHover: true }
      },
      "*"
    );
  }, LOCAL_TENANT_PUBLIC_ID);

  await expect(page.locator(".aapv-launcher")).toHaveCount(0);

  await page.evaluate((tenantPublicId) => {
    window.postMessage(
      {
        type: "aapv:init",
        tenantPublicId,
        widgetToken: "aapv_wgt_mock_retry_state",
        parentViewport: { width: 1366, height: 900, layout: "desktop", canHover: true }
      },
      window.location.origin
    );
  }, LOCAL_TENANT_PUBLIC_ID);
  await expect(page.locator(".aapv-launcher")).toBeVisible();

  await popup.evaluate((tenantPublicId) => {
    window.opener?.postMessage(
      {
        type: "aapv:init",
        tenantPublicId,
        widgetToken: "aapv_wgt_rebind",
        parentViewport: { width: 375, height: 667, layout: "phone", canHover: false }
      },
      "*"
    );
  }, LOCAL_TENANT_PUBLIC_ID);

  await expect(page.locator("#aapv-widget-root")).toHaveAttribute("data-layout", "desktop");
  await popup.close();
});

test("a truncated stream remains retryable instead of appearing complete", async ({ page }) => {
  const platformOrigin = new URL("/", test.info().project.use.baseURL as string).origin;

  await page.route(`${platformOrigin}/api/v1/widget/config**`, (route) =>
    fulfillJson(route, widgetConfig())
  );
  await page.route(`${platformOrigin}/api/v1/widget/sessions`, (route) =>
    fulfillJson(route, sessionPayload(false), 201)
  );
  await page.route(`${platformOrigin}/api/v1/widget/sessions/${SESSION_ID}/turns/stream`, (route) =>
    route.fulfill({
      status: 200,
      contentType: "text/event-stream",
      body: `event: message_started\ndata: ${JSON.stringify({
        status: "started",
        turn: { id: TURN_ID }
      })}`
    })
  );

  await page.goto(`/widget/v1/frame?tenant_public_id=${LOCAL_TENANT_PUBLIC_ID}`, {
    waitUntil: "domcontentloaded"
  });
  await page.evaluate((tenantPublicId) => {
    window.postMessage(
      {
        type: "aapv:init",
        tenantPublicId,
        widgetToken: "aapv_wgt_mock_retry_state",
        parentViewport: { width: 1366, height: 900, layout: "desktop", canHover: true }
      },
      window.location.origin
    );
  }, LOCAL_TENANT_PUBLIC_ID);

  await page.locator(".aapv-launcher").click();
  await page.locator("#aapv-message-input").fill("Consulta truncada.");
  await page.locator(".aapv-send").click();

  const assistant = page.locator(".aapv-message--assistant").last();
  await expect(assistant.locator("[data-action='retry-turn']")).toBeVisible();
  await expect(assistant).not.toContainText("Listo.");
});
