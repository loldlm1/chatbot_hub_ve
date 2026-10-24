import { expect, test } from "@playwright/test";

const PLATFORM_URL = process.env.PLATFORM_URL || "https://localhost:4443";
const TENANT_PUBLIC_ID = process.env.TENANT_PUBLIC_ID || "ten_tool_activity_smoke";
const SESSION_ID = "chat_sess_tool_activity_smoke";
const TURN_ID = "chat_turn_tool_activity_smoke";
const TOOL_ACTIVITY_TEXT = "Estoy revisando productos de limpieza disponibles.";
const NOW = new Date().toISOString();
const EXPIRES_AT = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString();

function widgetConfig() {
  return {
    config: {
      enabled: true,
      primary_color: "#0F8FA3",
      launcher_label: "Asistente IA",
      welcome_message: "Hola, soy el asistente IA de la tienda.",
      input_placeholder: "Pregunta por productos...",
      position: "bottom_right",
      suggested_prompts: []
    }
  };
}

function activeSnapshot() {
  return {
    session: {
      id: SESSION_ID,
      status: "active",
      origin: PLATFORM_URL,
      metadata: {},
      last_seen_at: NOW,
      expires_at: EXPIRES_AT
    },
    messages: [
      {
        role: "user",
        sequence: 1,
        content_redacted: "Necesito un limpiador para manchas.",
        metadata: {},
        inserted_at: NOW
      }
    ],
    turns: [
      {
        id: TURN_ID,
        status: "running",
        public_status: "tool_running",
        retry_count: 0,
        user_sequence: 1,
        assistant_sequence: null,
        inserted_at: NOW,
        completed_at: null,
        tool_activity_text: TOOL_ACTIVITY_TEXT,
        workflow_progress: {
          phase_id: "checking_catalog",
          label: "Consultando el catalogo",
          state: "active"
        }
      }
    ]
  };
}

function completedSnapshot() {
  return {
    session: {
      id: SESSION_ID,
      status: "active",
      origin: PLATFORM_URL,
      metadata: {},
      last_seen_at: NOW,
      expires_at: EXPIRES_AT
    },
    messages: [
      {
        role: "user",
        sequence: 1,
        content_redacted: "Necesito un limpiador para manchas.",
        metadata: {},
        inserted_at: NOW
      },
      {
        role: "assistant",
        sequence: 2,
        content_redacted: "Ya tengo una recomendacion lista.",
        metadata: {},
        inserted_at: NOW
      }
    ],
    turns: [
      {
        id: TURN_ID,
        status: "completed",
        public_status: "completed",
        retry_count: 0,
        user_sequence: 1,
        assistant_sequence: 2,
        inserted_at: NOW,
        completed_at: NOW
      }
    ]
  };
}

test("widget renders planner tool activity as transient status", async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== "chromium", "tool activity smoke runs once");

  let completed = false;

  await page.route(`${PLATFORM_URL}/api/v1/widget/config**`, async (route) => {
    await route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify(widgetConfig())
    });
  });

  await page.route(`${PLATFORM_URL}/api/v1/widget/sessions/${SESSION_ID}**`, async (route) => {
    await route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify(completed ? completedSnapshot() : activeSnapshot())
    });
  });

  await page.goto(`${PLATFORM_URL}/widget/v1/frame?tenant_public_id=${TENANT_PUBLIC_ID}`, {
    waitUntil: "domcontentloaded"
  });

  await page.evaluate(
    ({ tenantPublicId, sessionId }) => {
      window.localStorage.setItem(
        `aapv:session:${tenantPublicId}:${window.location.origin}`,
        sessionId
      );
    },
    { tenantPublicId: TENANT_PUBLIC_ID, sessionId: SESSION_ID }
  );

  await page.evaluate(
    ({ tenantPublicId }) => {
      window.postMessage(
        {
          type: "aapv:init",
          tenantPublicId,
          widgetToken: "aapv_wgt_mock_tool_activity",
          parentUrl: "https://store.example.test/products/limpiador",
          pageTitle: "Limpiador",
          parentViewport: { width: 1366, height: 900, layout: "desktop", canHover: true },
          frameVisible: true
        },
        window.location.origin
      );
    },
    { tenantPublicId: TENANT_PUBLIC_ID }
  );

  await expect(page.locator(".aapv-launcher")).toBeVisible();
  await page.locator(".aapv-launcher").click();
  await expect(page.locator(".aapv-panel")).toBeVisible();

  await expect(page.locator(".aapv-status")).toContainText("Consultando el catalogo");
  await expect(page.locator(".aapv-status__indicator")).toBeVisible();

  const pendingAssistant = page.locator(".aapv-message--assistant").last();
  await expect(pendingAssistant).toContainText("Consultando el catalogo");
  await expect(pendingAssistant.locator(".aapv-workflow-trail")).toBeVisible();
  await expect(pendingAssistant).not.toContainText(TOOL_ACTIVITY_TEXT);

  completed = true;

  await page.evaluate(() => {
    window.postMessage({ type: "aapv:visibility", visible: false }, window.location.origin);
    window.postMessage({ type: "aapv:visibility", visible: true }, window.location.origin);
  });

  await expect(page.locator(".aapv-status")).toHaveCount(0);

  const completedAssistant = page.locator(".aapv-message--assistant").last();
  await expect(completedAssistant).toContainText("Ya tengo una recomendacion lista.");
  await expect(completedAssistant).not.toContainText(TOOL_ACTIVITY_TEXT);
});
