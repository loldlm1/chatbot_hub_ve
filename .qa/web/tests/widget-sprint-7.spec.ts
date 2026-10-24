import { expect, test, type Locator, type Page } from "@playwright/test";

const TENANT_PUBLIC_ID = "ten_sprint_7_widget_smoke";
const SESSION_ID = "chat_sess_sprint_7_widget_smoke";
const TURN_ID = "chat_turn_sprint_7_widget_smoke";
const NOW = "2026-06-09T12:00:00Z";

type MockOptions = {
  accelerateWaitTimers?: boolean;
  cancelDelayMs?: number;
  terminalError?: boolean;
};

async function installMockWidgetApi(page: Page, options: MockOptions = {}) {
  await page.addInitScript(
    ({ accelerateWaitTimers, cancelDelayMs, expiresAt, now, sessionId, terminalError, turnId }) => {
      const nativeFetch = window.fetch.bind(window);
      const nativeSetTimeout = window.setTimeout.bind(window);
      const encoder = new TextEncoder();
      const state: {
        cancelCalls: number;
        streamController: ReadableStreamDefaultController<Uint8Array> | null;
      } = {
        cancelCalls: 0,
        streamController: null
      };

      if (accelerateWaitTimers) {
        window.setTimeout = ((handler: TimerHandler, timeout?: number, ...args: unknown[]) => {
          const requested = timeout || 0;
          const accelerated =
            requested >= 65_000 && requested <= 75_000
              ? 80
              : requested >= 95_000 && requested <= 105_000
                ? 180
                : requested;

          return nativeSetTimeout(handler, accelerated, ...args);
        }) as typeof window.setTimeout;
      }

      const apiState = { cancelCalls: 0 };
      (window as unknown as { __aapvSprint7?: typeof apiState }).__aapvSprint7 = apiState;

      const sse = (name: string, payload: unknown) =>
        `event: ${name}\ndata: ${JSON.stringify(payload)}\n\n`;

      const jsonResponse = (body: unknown, status = 200) =>
        new Response(JSON.stringify(body), {
          status,
          headers: { "content-type": "application/json" }
        });

      const sessionPayload = () => ({
        session: {
          id: sessionId,
          status: "active",
          origin: "https://store.example.test",
          metadata: {},
          last_seen_at: now,
          expires_at: expiresAt
        },
        messages: [],
        turns: []
      });

      const enqueue = (eventName: string, payload: unknown) => {
        state.streamController?.enqueue(encoder.encode(sse(eventName, payload)));
      };

      const streamResponse = () =>
        new Response(
          new ReadableStream<Uint8Array>({
            start(controller) {
              state.streamController = controller;

              enqueue("message_started", {
                status: "started",
                turn: {
                  id: turnId,
                  status: "running",
                  public_status: "thinking"
                }
              });

              enqueue("workflow_progress", {
                progress: {
                  phase_id: "planning",
                  label: "Organizando la mejor respuesta",
                  state: "active"
                },
                turn: { id: turnId, status: "running", public_status: "thinking" }
              });

              enqueue("workflow_progress", {
                progress: {
                  phase_id: "capability_review",
                  label: "Revisando capacidades disponibles",
                  state: "active"
                },
                turn: { id: turnId, status: "running", public_status: "thinking" }
              });

              enqueue("workflow_progress", {
                progress: {
                  phase_id: "checking_catalog",
                  label: "Consultando el catalogo",
                  state: "active"
                },
                turn: { id: turnId, status: "running", public_status: "tool_running" }
              });

              enqueue("workflow_progress", {
                progress: {
                  phase_id: "validating_evidence",
                  label: "Validando evidencia disponible",
                  state: "active"
                },
                turn: { id: turnId, status: "running", public_status: "thinking" }
              });

              if (terminalError) {
                nativeSetTimeout(() => {
                  enqueue("error", {
                    turn: { id: turnId, status: "failed", public_status: "failed" },
                    error: {
                      code: "assistant_unavailable",
                      message: "Assistant unavailable"
                    }
                  });
                  state.streamController?.close();
                  state.streamController = null;
                }, 1_000);

                return;
              }

              if (accelerateWaitTimers) {
                nativeSetTimeout(() => {
                  enqueue("workflow_progress", {
                    progress: {
                      phase_id: "long_wait",
                      label: "Esto esta tardando mas de lo normal",
                      state: "waiting"
                    },
                    turn: { id: turnId, status: "running", public_status: "thinking" }
                  });
                }, 80);

                nativeSetTimeout(() => {
                  enqueue("workflow_progress", {
                    progress: {
                      phase_id: "degraded_wait",
                      label: "Seguimos trabajando; puedes detener si lo prefieres",
                      state: "degraded"
                    },
                    turn: { id: turnId, status: "running", public_status: "thinking" }
                  });
                }, 180);
              }
            },
            cancel() {
              state.streamController = null;
            }
          }),
          {
            status: 200,
            headers: { "content-type": "text/event-stream" }
          }
        );

      window.fetch = async (input: RequestInfo | URL, init?: RequestInit) => {
        const request = input instanceof Request ? input : null;
        const url = new URL(request?.url || input.toString(), window.location.href);
        const method = (request?.method || init?.method || "GET").toUpperCase();

        if (method === "GET" && url.pathname === "/api/v1/widget/config") {
          return jsonResponse({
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
        }

        if (method === "POST" && url.pathname === "/api/v1/widget/sessions") {
          return jsonResponse(sessionPayload(), 201);
        }

        if (method === "GET" && url.pathname === `/api/v1/widget/sessions/${sessionId}`) {
          return jsonResponse(sessionPayload());
        }

        if (
          method === "POST" &&
          url.pathname === `/api/v1/widget/sessions/${sessionId}/turns/stream`
        ) {
          return streamResponse();
        }

        if (
          method === "POST" &&
          url.pathname ===
            `/api/v1/widget/sessions/${sessionId}/turns/${turnId}/cancel`
        ) {
          state.cancelCalls += 1;
          apiState.cancelCalls = state.cancelCalls;

          enqueue("cancelling", {
            status: "cancelling",
            turn: {
              id: turnId,
              status: "running",
              public_status: "thinking",
              cancellation_requested: true
            }
          });

          return await new Promise<Response>((resolve) => {
            nativeSetTimeout(() => {
              enqueue("cancelled", {
                message: "Respuesta detenida.",
                turn: { id: turnId, status: "cancelled", public_status: "cancelled" }
              });
              state.streamController?.close();
              state.streamController = null;

              resolve(
                jsonResponse(
                  {
                    status: "cancelling",
                    turn: {
                      id: turnId,
                      status: "running",
                      public_status: "thinking",
                      cancellation_requested: true
                    }
                  },
                  202
                )
              );
            }, cancelDelayMs || 0);
          });
        }

        return nativeFetch(input, init);
      };
    },
    {
      accelerateWaitTimers: options.accelerateWaitTimers === true,
      cancelDelayMs: options.cancelDelayMs || 0,
      expiresAt: "2026-06-16T12:00:00Z",
      now: NOW,
      sessionId: SESSION_ID,
      terminalError: options.terminalError === true,
      turnId: TURN_ID
    }
  );
}

async function openWidgetAndSend(page: Page) {
  const viewport = page.viewportSize() || { width: 1366, height: 900 };

  await page.goto(`/widget/v1/frame?tenant_public_id=${TENANT_PUBLIC_ID}`, {
    waitUntil: "domcontentloaded"
  });

  await page.evaluate(
    ({ tenantPublicId, viewport }) => {
      window.postMessage(
        {
          type: "aapv:init",
          tenantPublicId,
          widgetToken: "aapv_wgt_mock_sprint_7",
          parentUrl: "https://store.example.test/products/sprint-7",
          pageTitle: "Sprint 7 product",
          parentViewport: {
            width: viewport.width,
            height: viewport.height,
            layout: viewport.width < 640 ? "phone" : "desktop",
            canHover: viewport.width >= 640
          },
          frameVisible: true
        },
        window.location.origin
      );
    },
    { tenantPublicId: TENANT_PUBLIC_ID, viewport }
  );

  await expect(page.locator(".aapv-launcher")).toBeVisible();
  await page.locator(".aapv-launcher").click();
  await expect(page.locator(".aapv-panel")).toBeVisible();
  await page.locator("#aapv-message-input").fill("Necesito una recomendacion.");
  await page.locator(".aapv-send").click();

  const assistant = page.locator(".aapv-message--assistant").last();
  await expect(assistant).toBeVisible();
  return assistant;
}

async function assertWidgetLayoutStable(
  page: Page,
  assistant: Locator,
  opts: { expectWorkflowTrail?: boolean } = {}
) {
  if (opts.expectWorkflowTrail !== false) {
    await expect(assistant.locator(".aapv-workflow-trail")).toBeVisible();
  }

  const issues = await page.evaluate(() => {
    const selectors = [
      ".aapv-panel",
      ".aapv-thread",
      ".aapv-message--assistant:last-of-type",
      ".aapv-workflow-trail",
      ".aapv-composer"
    ];

    const visible = (element: Element) => {
      const style = window.getComputedStyle(element);
      const rect = element.getBoundingClientRect();
      return style.display !== "none" && style.visibility !== "hidden" && rect.width > 0;
    };

    const overflowIssues = selectors.flatMap((selector) => {
      const element = document.querySelector(selector);
      if (!element || !visible(element)) return [];

      const htmlElement = element as HTMLElement;
      const horizontalOverflow = htmlElement.scrollWidth - htmlElement.clientWidth;

      return horizontalOverflow > 2 ? [`${selector}:overflow:${horizontalOverflow}`] : [];
    });

    const panel = document.querySelector(".aapv-panel");
    const composer = document.querySelector(".aapv-composer");
    const lastAssistant = Array.from(document.querySelectorAll(".aapv-message--assistant")).at(-1);

    if (!panel || !composer || !lastAssistant) return overflowIssues;

    const panelRect = panel.getBoundingClientRect();
    const composerRect = composer.getBoundingClientRect();
    const assistantRect = lastAssistant.getBoundingClientRect();
    const intersects =
      composerRect.left < assistantRect.right &&
      composerRect.right > assistantRect.left &&
      composerRect.top < assistantRect.bottom &&
      composerRect.bottom > assistantRect.top;

    if (panelRect.left < -1 || panelRect.right > window.innerWidth + 1) {
      overflowIssues.push("panel:viewport");
    }

    if (intersects) {
      overflowIssues.push("composer:overlaps-assistant-message");
    }

    return overflowIssues;
  });

  expect(issues).toEqual([]);
}

test("widget progress trail and long-wait states stay stable on active workflow", async ({
  page
}) => {
  await installMockWidgetApi(page, { accelerateWaitTimers: true });

  const assistant = await openWidgetAndSend(page);

  await expect(assistant).toContainText("Organizando la mejor respuesta");
  await expect(assistant).toContainText("Revisando capacidades disponibles");
  await expect(assistant).toContainText("Consultando el catalogo");
  await expect(assistant).toContainText("Validando evidencia disponible");
  await expect(assistant).toContainText("Esto esta tardando mas de lo normal");
  await expect(assistant).toContainText("Seguimos trabajando; puedes detener si lo prefieres");
  await expect(assistant).not.toContainText("Pensando...");
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
  await assertWidgetLayoutStable(page, assistant);
});

test("widget keeps retry hidden while running and shows it after terminal error", async ({
  page
}) => {
  await installMockWidgetApi(page, { terminalError: true });

  const assistant = await openWidgetAndSend(page);

  await expect(assistant).toContainText("Revisando capacidades disponibles");
  await expect(assistant).toContainText("Validando evidencia disponible");
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
  await expect(page.locator("[data-action='cancel']")).toBeVisible();

  await expect(assistant).toContainText("No pude completar la respuesta ahora");
  await expect(page.locator("[data-action='cancel']")).toHaveCount(0);
  await expect(assistant.locator("[data-action='retry-turn']")).toBeVisible();
  await assertWidgetLayoutStable(page, assistant, { expectWorkflowTrail: false });
});

test("widget cancel request settles before terminal retry is available", async ({ page }) => {
  await installMockWidgetApi(page, { cancelDelayMs: 400 });

  const assistant = await openWidgetAndSend(page);

  await expect(assistant.locator(".aapv-workflow-trail")).toBeVisible();
  await expect(assistant.locator("[data-action='retry-turn']")).toHaveCount(0);
  await expect(page.locator("[data-action='cancel']")).toBeVisible();
  await assertWidgetLayoutStable(page, assistant);

  await page.locator("[data-action='cancel']").click();

  await expect(assistant).toContainText("Respuesta detenida.");
  await expect(page.locator("[data-action='cancel']")).toHaveCount(0);
  await expect(assistant.locator("[data-action='retry-turn']")).toBeVisible();

  const cancelCalls = await page.evaluate(
    () => (window as unknown as { __aapvSprint7?: { cancelCalls: number } }).__aapvSprint7?.cancelCalls
  );

  expect(cancelCalls).toBe(1);
  await assertWidgetLayoutStable(page, assistant, { expectWorkflowTrail: false });
});
