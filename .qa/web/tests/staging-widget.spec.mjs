import { expect, test } from "@playwright/test";

const BASE_URL = process.env.BASE_URL || "http://82.39.186.26:34161/ve/es";
const PLATFORM_URL = process.env.PLATFORM_URL || "http://82.39.186.26:34160";
const TENANT_PUBLIC_ID = process.env.TENANT_PUBLIC_ID || "ten_b_4zorHBybq1pf-v";
const RESTORE_SESSION_ID = process.env.RESTORE_SESSION_ID || "";
const CURRENT_CLEARANCE_SELECTOR =
  "[data-agentic-assistant-platform-clearance]";
const CURRENT_PROTECTED_CONTENT_SELECTOR =
  "[data-agentic-assistant-platform-protected-content]";
const WIDGET_BOOT_TIMEOUT_MS = 20_000;

const iframeLocator = (page) => page.locator('iframe[src*="/widget/v1/frame"]');
const frameLocator = (page) =>
  page.frameLocator('iframe[src*="/widget/v1/frame"]');

async function boxFor(locator) {
  const box = await locator.boundingBox();
  expect(box).toBeTruthy();
  return box;
}

async function scrollToFirstClearanceTarget(page, target) {
  await page.evaluate((targetName) => {
    document
      .querySelector(
        [
          `[data-agentic-assistant-platform-clearance="${targetName}"]`,
          `[data-agentic-assistant-platform-clearance-target="${targetName}"]`,
        ].join(","),
      )
      ?.scrollIntoView({ block: "end", inline: "nearest" });
  }, target);
  await page.waitForTimeout(350);
}

async function widgetVisibility(page) {
  return await page
    .locator("#aapv-widget-iframe-container")
    .evaluate((element) => {
      const style = window.getComputedStyle(element);

      return {
        pointerEvents: style.pointerEvents,
        visibility: style.visibility,
      };
    });
}

async function expectDockedBottomRight(page, label) {
  const viewport = page.viewportSize() || { width: 1366, height: 900 };
  const widgetBox = await boxFor(iframeLocator(page));
  const visibility = await widgetVisibility(page);
  const expectedGutter = viewport.width <= 520 ? 8 : 16;
  const right = viewport.width - widgetBox.x - widgetBox.width;
  const bottom = viewport.height - widgetBox.y - widgetBox.height;

  expect(visibility.visibility, `${label} is visible`).toBe("visible");
  expect(
    right,
    `${label} stays in the configured right dock`,
  ).toBeGreaterThanOrEqual(expectedGutter - 1);
  expect(
    right,
    `${label} stays in the configured right dock`,
  ).toBeLessThanOrEqual(expectedGutter + 1);
  expect(
    bottom,
    `${label} stays in the configured bottom dock`,
  ).toBeGreaterThanOrEqual(expectedGutter - 1);
  expect(
    bottom,
    `${label} stays in the configured bottom dock`,
  ).toBeLessThanOrEqual(expectedGutter + 1);
}

async function installFixedCartBlocker(page) {
  await page.evaluate(() => {
    document.body.dataset.aapvOverlapPreviousPath = [
      window.location.pathname,
      window.location.search,
      window.location.hash,
    ].join("");

    const segments = window.location.pathname.split("/").filter(Boolean);
    const prefix =
      segments.length >= 2 ? `/${segments[0]}/${segments[1]}` : "";

    window.history.pushState({}, "", `${prefix}/cart?aapv_overlap_smoke=1`);

    const blocker = document.createElement("button");
    blocker.dataset.agenticAssistantPlatformClearance = "cart-checkout";
    blocker.dataset.agenticAssistantPlatformClearanceTarget = "cart-checkout";
    blocker.dataset.agenticAssistantPlatformClearancePriority = "hard";
    blocker.dataset.agenticAssistantPlatformProtectedContent = "cart-checkout";
    blocker.textContent = "Checkout";
    blocker.style.position = "fixed";
    blocker.style.right = "0";
    blocker.style.bottom = "0";
    blocker.style.width = "180px";
    blocker.style.height = "120px";
    blocker.style.zIndex = "2147482000";
    blocker.setAttribute("data-aapv-overlap-smoke", "cart-checkout");
    document.body.appendChild(blocker);
  });
}

async function removeFixedCartBlocker(page) {
  await page.evaluate(() => {
    document
      .querySelector("[data-aapv-overlap-smoke='cart-checkout']")
      ?.remove();

    const previousPath = document.body.dataset.aapvOverlapPreviousPath || "/";
    delete document.body.dataset.aapvOverlapPreviousPath;
    window.history.pushState({}, "", previousPath);
  });
}

async function scriptWidgetPolicy(page) {
  const script = page.locator('script[src*="/widget/v1/embed.js"]');

  return await script.evaluate((element) => ({
    clearanceSelector: element.getAttribute("data-clearance-selector") || "",
    protectedContentSelector:
      element.getAttribute("data-protected-content-selector") || "",
    clearancePolicy: element.getAttribute("data-clearance-policy") || "",
  }));
}

async function boxesOverlap(firstLocator, secondLocator) {
  const [first, second] = await Promise.all([
    firstLocator.boundingBox(),
    secondLocator.boundingBox(),
  ]);

  expect(first).toBeTruthy();
  expect(second).toBeTruthy();

  const width =
    Math.min(first.x + first.width, second.x + second.width) -
    Math.max(first.x, second.x);
  const height =
    Math.min(first.y + first.height, second.y + second.height) -
    Math.max(first.y, second.y);

  return width > 4 && height > 4;
}

async function closeWidgetPanel(page) {
  await page.evaluate(() => {
    window.AgenticAssistantPlatformVeWidget?.close?.();
  });
  await page.mouse.move(8, 8);
  await expect(frameLocator(page).locator(".aapv-panel")).toHaveCount(0);
  await expect(frameLocator(page).locator(".aapv-launcher")).toBeVisible();
}

function recordWidgetImageFailures(page) {
  const failures = [];

  page.on("console", (message) => {
    const text = message.text();
    if (
      message.type() === "error" &&
      text.includes("Content Security Policy") &&
      text.includes("img-src")
    ) {
      failures.push(text);
    }
  });

  page.on("requestfailed", (request) => {
    const failure = request.failure();
    if (failure?.errorText === "csp" && request.resourceType() === "image") {
      failures.push(`${request.url()} ${failure.errorText}`);
    }
  });

  return failures;
}

test("staging storefront renders a healthy Platform widget shell", async ({
  page,
}, testInfo) => {
  test.setTimeout(60_000);

  const project = testInfo.project.name;
  const viewport = page.viewportSize() || { width: 1366, height: 900 };

  const configResponsePromise = page.waitForResponse(
    (response) =>
      response.request().method() === "GET" &&
      response.url().includes("/api/v1/widget/config"),
    { timeout: 20_000 },
  );

  await page.goto(BASE_URL, { waitUntil: "domcontentloaded" });

  const script = page.locator('script[src*="/widget/v1/embed.js"]');
  await expect(script).toHaveCount(1, { timeout: WIDGET_BOOT_TIMEOUT_MS });
  await expect(script).toHaveAttribute("data-tenant-public-id", /^ten_/);
  expect(
    await script.evaluate((element) => {
      const token = element.getAttribute("data-widget-token");
      element.setAttribute("data-widget-token", "[redacted]");
      return token?.startsWith("aapv_wgt_");
    }),
    "widget token attribute is present and type-scoped",
  ).toBe(true);

  const configResponse = await configResponsePromise;
  expect(configResponse.status(), "Platform widget config status").toBe(200);

  const iframe = iframeLocator(page);
  await expect(iframe).toHaveCount(1);
  await expect(iframe).toBeVisible();

  const frame = frameLocator(page);
  await expect(frame.locator(".aapv-launcher")).toBeVisible();
  await expect(frame.locator(".aapv-assistant-glyph")).toBeVisible();

  const closedBox = await boxFor(iframe);
  expect(closedBox.width, "closed launcher width").toBeLessThanOrEqual(96);
  expect(closedBox.height, "closed launcher height").toBeLessThanOrEqual(96);

  const surfaceBox = await boxFor(frame.locator(".aapv-launcher__surface"));
  const markBox = await boxFor(frame.locator(".aapv-launcher__mark"));
  const glyphBox = await boxFor(frame.locator(".aapv-assistant-glyph").first());
  const surfaceCenter = {
    x: surfaceBox.x + surfaceBox.width / 2,
    y: surfaceBox.y + surfaceBox.height / 2,
  };
  const markCenter = {
    x: markBox.x + markBox.width / 2,
    y: markBox.y + markBox.height / 2,
  };
  const glyphCenter = {
    x: glyphBox.x + glyphBox.width / 2,
    y: glyphBox.y + glyphBox.height / 2,
  };
  expect(
    Math.abs(surfaceCenter.x - markCenter.x),
    "blue mark is centered in launcher surface",
  ).toBeLessThanOrEqual(1);
  expect(
    Math.abs(surfaceCenter.y - markCenter.y),
    "blue mark is vertically centered in launcher surface",
  ).toBeLessThanOrEqual(1);
  expect(
    Math.abs(markCenter.x - glyphCenter.x),
    "assistant glyph is centered in blue mark",
  ).toBeLessThanOrEqual(3);
  expect(
    Math.abs(markCenter.y - glyphCenter.y),
    "assistant glyph is vertically centered in blue mark",
  ).toBeLessThanOrEqual(3);

  if (project === "chromium") {
    await frame.locator(".aapv-launcher").hover();
    await expect
      .poll(async () => (await boxFor(iframe)).width, {
        message: "desktop hover expands launcher",
      })
      .toBeGreaterThan(180);

    const expandedBox = await boxFor(iframe);
    expect(
      Math.abs(expandedBox.y - closedBox.y),
      "desktop hover does not shift launcher vertically",
    ).toBeLessThanOrEqual(1);

    const titleBox = await boxFor(frame.locator(".aapv-launcher__text"));
    const statusBox = await boxFor(frame.locator(".aapv-launcher__meta"));
    const titleCenter = titleBox.x + titleBox.width / 2;
    const statusCenter = statusBox.x + statusBox.width / 2;
    expect(
      Math.abs(titleCenter - statusCenter),
      "expanded status is centered under title",
    ).toBeLessThanOrEqual(5);
  } else if (project === "tablet") {
    await frame.locator(".aapv-launcher").hover();
    await page.waitForTimeout(250);
    const tabletHoverBox = await boxFor(iframe);
    expect(
      tabletHoverBox.width,
      "tablet hover remains compact",
    ).toBeLessThanOrEqual(96);
    expect(
      tabletHoverBox.height,
      "tablet hover remains compact",
    ).toBeLessThanOrEqual(96);
  }

  await frame.locator(".aapv-launcher").click();
  await expect(frame.locator(".aapv-panel")).toBeVisible();

  if (project === "phone" || project === "short-phone") {
    const composerAutofocused = await frame
      .locator("#aapv-message-input")
      .evaluate((element) => {
        return document.activeElement === element;
      });
    expect(
      composerAutofocused,
      "phone does not auto-focus composer on open",
    ).toBe(false);
  }

  const promptCount = await frame.locator(".aapv-prompt").count();
  expect(promptCount, "Platform-controlled prompts").toBeGreaterThan(0);

  const panelRadius = await frame.locator(".aapv-panel").evaluate((element) => {
    return Number.parseFloat(
      window.getComputedStyle(element).borderTopLeftRadius,
    );
  });
  expect(panelRadius, "open panel radius").toBeGreaterThan(0);

  const panelShadow = await frame.locator(".aapv-panel").evaluate((element) => {
    return window.getComputedStyle(element).boxShadow;
  });
  expect(panelShadow, "open panel avoids clipped square shadow").toBe("none");

  const openBox = await boxFor(iframe);

  if (project === "phone" || project === "short-phone") {
    expect(openBox.width, "phone sheet width").toBeLessThanOrEqual(
      viewport.width,
    );
    expect(openBox.height, "phone sheet height").toBeLessThanOrEqual(
      viewport.height,
    );
  } else {
    expect(openBox.width, "desktop/tablet panel width").toBeLessThanOrEqual(
      430,
    );
    expect(openBox.height, "desktop/tablet panel height").toBeLessThanOrEqual(
      700,
    );
  }

  const composerBox = await boxFor(frame.locator(".aapv-composer"));
  expect(
    composerBox.y + composerBox.height,
    "composer stays inside viewport",
  ).toBeLessThanOrEqual(viewport.height + 1);

  await page.evaluate(() => {
    window.history.pushState({}, "", `${window.location.pathname}?aapv_smoke=1`);
  });
  await page.waitForTimeout(300);

  await expect(iframeLocator(page)).toHaveCount(1);
  await expect(frameLocator(page).locator(".aapv-panel")).toBeVisible();

  await closeWidgetPanel(page);
  await expect
    .poll(async () => (await boxFor(iframeLocator(page))).width, {
      message: "close returns to compact shell",
    })
    .toBeLessThanOrEqual(96);
  expect(
    (await boxFor(iframeLocator(page))).height,
    "closed shell height after close",
  ).toBeLessThanOrEqual(96);
});

test("staging widget keeps catalog stable and honors clearance policy", async ({
  page,
}) => {
  await page.goto(BASE_URL, { waitUntil: "domcontentloaded" });

  const script = page.locator('script[src*="/widget/v1/embed.js"]');
  await expect(script).toHaveCount(1, { timeout: WIDGET_BOOT_TIMEOUT_MS });
  await expect(script).toHaveAttribute(
    "data-clearance-selector",
    CURRENT_CLEARANCE_SELECTOR,
  );
  await expect(script).toHaveAttribute(
    "data-protected-content-selector",
    CURRENT_PROTECTED_CONTENT_SELECTOR,
  );
  await expect(script).toHaveAttribute(
    "data-clearance-policy",
    /^(ecommerce-stable-v2|ecommerce-compact-hide-v3)$/,
  );
  const widgetPolicy = await scriptWidgetPolicy(page);

  await expect(iframeLocator(page)).toBeVisible();
  await expect(frameLocator(page).locator(".aapv-launcher")).toBeVisible();
  await expectDockedBottomRight(page, "closed catalog launcher");

  await scrollToFirstClearanceTarget(page, "product-quick-add");
  await expectDockedBottomRight(
    page,
    "closed catalog launcher near product cards",
  );

  await frameLocator(page).locator(".aapv-launcher").click();
  await expect(frameLocator(page).locator(".aapv-panel")).toBeVisible();
  expect(
    await widgetVisibility(page),
    "open panel ignores host clearance targets",
  ).toMatchObject({ visibility: "visible" });
  await closeWidgetPanel(page);

  await installFixedCartBlocker(page);
  await expect(page.locator(CURRENT_CLEARANCE_SELECTOR).first()).toBeVisible();
  await expect(
    page.locator(CURRENT_PROTECTED_CONTENT_SELECTOR).first(),
  ).toBeVisible();
  await expect(iframeLocator(page)).toHaveCount(1);

  if (widgetPolicy.clearancePolicy === "ecommerce-compact-hide-v3") {
    await expect
      .poll(async () => (await widgetVisibility(page)).visibility, {
        message: "compact launcher hides when it overlaps cart checkout",
      })
      .toBe("hidden");
  } else {
    await expect
      .poll(async () => (await widgetVisibility(page)).visibility, {
        message: "stable launcher stays visible near cart checkout",
      })
      .toBe("visible");
    await expect
      .poll(
        async () =>
          boxesOverlap(
            iframeLocator(page),
            page.locator("[data-aapv-overlap-smoke='cart-checkout']"),
          ),
        {
          message: "stable launcher avoids hard protected cart checkout region",
        },
      )
      .toBe(false);
  }

  await removeFixedCartBlocker(page);
  await expect
    .poll(async () => (await widgetVisibility(page)).visibility, {
      message: "compact launcher reappears after cart overlap clears",
    })
    .toBe("visible");
});

test("staging preview exposes unread badge and product card rendering", async ({
  page,
}, testInfo) => {
  test.skip(
    testInfo.project.name !== "chromium",
    "direct preview rendering check runs once",
  );

  await page.setViewportSize({ width: 384, height: 620 });

  await page.addInitScript(
    ({ tenantPublicId }) => {
      window.localStorage.setItem(
        `aapv:ui:${tenantPublicId}:preview`,
        JSON.stringify({ open: false, unreadCount: 1, ts: Date.now() }),
      );
    },
    { tenantPublicId: TENANT_PUBLIC_ID },
  );

  await page.goto(
    `${PLATFORM_URL}/widget/v1/frame?tenant_public_id=${TENANT_PUBLIC_ID}&preview=true`,
    {
      waitUntil: "domcontentloaded",
    },
  );

  await expect(page.locator(".aapv-launcher")).toBeVisible();
  await expect(page.locator(".aapv-launcher__badge")).toHaveText("1");
  await expect(page.locator(".aapv-assistant-glyph").first()).toBeVisible();

  const launcherBox = await boxFor(page.locator(".aapv-launcher"));
  const badgeBox = await boxFor(page.locator(".aapv-launcher__badge"));
  expect(badgeBox.x, "badge left edge is not clipped").toBeGreaterThanOrEqual(
    launcherBox.x,
  );
  expect(badgeBox.y, "badge top edge is not clipped").toBeGreaterThanOrEqual(
    launcherBox.y,
  );
  expect(
    badgeBox.x + badgeBox.width,
    "badge right edge is not clipped",
  ).toBeLessThanOrEqual(launcherBox.x + launcherBox.width);

  await page.locator(".aapv-launcher").click();
  await expect(page.locator(".aapv-panel")).toBeVisible();
  await expect(page.locator(".aapv-launcher__badge")).toHaveCount(0);

  const panelBox = await boxFor(page.locator(".aapv-panel"));
  const closeBox = await boxFor(page.locator("[data-action='close']"));
  expect(
    closeBox.x + closeBox.width,
    "preview close button stays inside panel",
  ).toBeLessThanOrEqual(panelBox.x + panelBox.width);

  await expect(page.locator(".aapv-prompt").first()).toHaveText(
    "Vista previa de 3 productos",
  );
  await page.locator("#aapv-message-input").fill("Vista previa de 5 productos");
  await page.locator(".aapv-send").click();

  const sendBox = await boxFor(page.locator(".aapv-send"));
  expect(
    sendBox.x + sendBox.width,
    "preview send button stays inside panel",
  ).toBeLessThanOrEqual(panelBox.x + panelBox.width);

  const assistantMessage = page.locator(".aapv-message--assistant").last();
  await expect(page.locator(".aapv-message__meta")).toHaveCount(2);
  await expect(page.locator(".aapv-message__meta").first()).toContainText(
    /:\d{2}/,
  );
  await expect(assistantMessage.locator(".aapv-product-card")).toHaveCount(5);
  await expect(assistantMessage.locator(".aapv-product-card__key")).toHaveCount(
    0,
  );
  await expect(
    assistantMessage.locator(".aapv-product-card__action"),
  ).toHaveCount(5);
  await expect(
    assistantMessage.locator(".aapv-product-card").first(),
  ).toContainText("Camiseta casual");
  await expect(
    assistantMessage.locator(".aapv-product-carousel__header span").first(),
  ).toHaveText("Recomendaciones");
  await expect(
    assistantMessage.locator(".aapv-product-carousel__header"),
  ).toContainText("5 productos");

  const rail = assistantMessage.locator(".aapv-product-carousel__rail");
  expect(
    await rail.evaluate((element) => element.scrollWidth > element.clientWidth),
    "multi-product preview is intentionally scrollable",
  ).toBe(true);
  await rail.evaluate((element) => {
    element.scrollLeft = element.scrollWidth;
  });
  const lastReachable = await assistantMessage
    .locator(".aapv-product-card")
    .last()
    .evaluate((card) => {
      const railElement = card.closest(".aapv-product-carousel__rail");
      const cardBox = card.getBoundingClientRect();
      const railBox = railElement.getBoundingClientRect();
      return cardBox.left < railBox.right && cardBox.right > railBox.left;
    });
  expect(
    lastReachable,
    "last product card is reachable by horizontal scroll",
  ).toBe(true);
});

test("widget frame distinguishes provider rate-limit retry cooldown", async ({
  page,
}, testInfo) => {
  test.skip(
    testInfo.project.name !== "chromium",
    "mocked provider-rate-limit check runs once",
  );

  const sessionId = "chat_sess_mock_rate_limit";
  const turnId = "chat_turn_mock_rate_limit";
  let streamAttempts = 0;

  await page.route(`${PLATFORM_URL}/api/v1/widget/config**`, async (route) => {
    await route.fulfill({
      status: 200,
      contentType: "application/json",
      body: JSON.stringify({
        config: {
          enabled: true,
          primary_color: "#0F8FA3",
          launcher_label: "Asistente IA",
          welcome_message: "Hola, soy el asistente IA de la tienda.",
          input_placeholder: "Pregunta por productos...",
          position: "bottom_right",
          suggested_prompts: [],
        },
      }),
    });
  });

  await page.route(`${PLATFORM_URL}/api/v1/widget/sessions`, async (route) => {
    await route.fulfill({
      status: 201,
      contentType: "application/json",
      body: JSON.stringify({
        session: { id: sessionId, status: "active" },
        messages: [],
        turns: [],
      }),
    });
  });

  const fulfillCompletedTurn = async (route) => {
    streamAttempts += 1;

    await route.fulfill({
      status: 200,
      contentType: "text/event-stream",
      body: [
        `event: message_started\ndata: ${JSON.stringify({ status: "started", turn: { id: turnId } })}`,
        `event: completed\ndata: ${JSON.stringify({
          turn: { id: turnId, status: "completed", public_status: "completed" },
          assistant_response: {
            role: "assistant",
            content_redacted: "Listo, ya puedo responder.",
            inserted_at: new Date().toISOString(),
            metadata: {},
          },
          grounding: {},
        })}`,
        "",
      ].join("\n\n"),
    });
  };

  await page.route(
    `${PLATFORM_URL}/api/v1/widget/sessions/${sessionId}/turns/stream`,
    async (route) => {
      streamAttempts += 1;

      await route.fulfill({
        status: 200,
        contentType: "text/event-stream",
        body: [
          `event: message_started\ndata: ${JSON.stringify({ status: "started", turn: { id: turnId } })}`,
          `event: error\ndata: ${JSON.stringify({
            turn: { id: turnId, status: "failed", public_status: "failed" },
            error: {
              code: "assistant_rate_limited",
              message: "Assistant is temporarily rate limited",
              retry_after_ms: 1000,
              retry: { after_ms: 1000 },
            },
          })}`,
          "",
        ].join("\n\n"),
      });
    },
  );

  await page.route(
    `${PLATFORM_URL}/api/v1/widget/sessions/${sessionId}/turns/${turnId}/retry/stream`,
    fulfillCompletedTurn,
  );

  await page.goto(
    `${PLATFORM_URL}/widget/v1/frame?tenant_public_id=${TENANT_PUBLIC_ID}`,
    {
      waitUntil: "domcontentloaded",
    },
  );

  await page.evaluate(
    ({ tenantPublicId }) => {
      window.postMessage(
        {
          type: "aapv:init",
          tenantPublicId,
          widgetToken: "aapv_wgt_mock_rate_limit",
          parentUrl: "https://store.example.test/products/1",
          pageTitle: "Mock product",
          parentViewport: {
            width: 1366,
            height: 900,
            layout: "desktop",
            canHover: true,
          },
          frameVisible: true,
        },
        window.location.origin,
      );
    },
    { tenantPublicId: TENANT_PUBLIC_ID },
  );

  await expect(page.locator(".aapv-launcher")).toBeVisible();
  await page.locator(".aapv-launcher").click();
  await expect(page.locator(".aapv-panel")).toBeVisible();

  await page.locator("#aapv-message-input").fill("Hola");
  await page.locator(".aapv-send").click();

  const assistantMessage = page.locator(".aapv-message--assistant").last();
  await expect(assistantMessage).toContainText("proveedor de IA");

  const retryButton = assistantMessage.locator("[data-action='retry-turn']");
  await expect(retryButton).toBeDisabled();
  await expect(retryButton).toContainText("Reintentar en");
  expect(streamAttempts, "cooldown prevents an immediate retry loop").toBe(1);

  await expect(retryButton).toBeEnabled({ timeout: 2500 });
  await retryButton.click();
  await expect(assistantMessage).toContainText("Listo, ya puedo responder.");
  expect(streamAttempts, "retry is sent only after cooldown expires").toBe(2);
});

test("staging widget restores product chat without empty flash or broken images", async ({
  page,
}, testInfo) => {
  test.skip(
    testInfo.project.name !== "chromium",
    "restored-session smoke runs once",
  );
  test.skip(
    !RESTORE_SESSION_ID,
    "set RESTORE_SESSION_ID to a chat_sess_* with product cards",
  );

  const parentOrigin = new URL(BASE_URL).origin;
  const productUrl = new URL(
    "/products/demo-ferreteria-herramientas-manguera-flexible-lavamanos",
    BASE_URL,
  ).toString();
  const imageFailures = recordWidgetImageFailures(page);
  let delayedSnapshot = false;
  let releaseSnapshot;
  let markSnapshotStarted;
  const snapshotStarted = new Promise((resolve) => {
    markSnapshotStarted = resolve;
  });
  const snapshotRelease = new Promise((resolve) => {
    releaseSnapshot = resolve;
  });

  await page.route(
    `${PLATFORM_URL}/api/v1/widget/sessions/${RESTORE_SESSION_ID}**`,
    async (route) => {
      if (!delayedSnapshot) {
        delayedSnapshot = true;
        markSnapshotStarted();
        await snapshotRelease;
      }

      await route.continue();
    },
  );

  await page.addInitScript(
    ({ parentOrigin: storedParentOrigin, sessionId, tenantPublicId }) => {
      window.localStorage.setItem(
        `aapv:session:${tenantPublicId}:${storedParentOrigin}`,
        sessionId,
      );
      window.localStorage.setItem(
        `aapv:ui:${tenantPublicId}:${storedParentOrigin}`,
        JSON.stringify({ open: true, unreadCount: 0, ts: Date.now() }),
      );
    },
    {
      parentOrigin,
      sessionId: RESTORE_SESSION_ID,
      tenantPublicId: TENANT_PUBLIC_ID,
    },
  );

  await page.goto(productUrl, { waitUntil: "domcontentloaded" });

  await expect
    .poll(async () => delayedSnapshot, {
      message: "stored widget session snapshot request started",
      timeout: 10_000,
    })
    .toBe(true);
  await snapshotStarted;

  const frame = frameLocator(page);
  await expect(frame.locator(".aapv-panel")).toBeVisible();
  await expect(frame.locator(".aapv-restore")).toBeVisible();
  await expect(frame.locator(".aapv-empty")).toHaveCount(0);
  releaseSnapshot();

  await expect(frame.locator(".aapv-message--assistant").last()).toBeVisible({
    timeout: 30_000,
  });
  await expect(frame.locator(".aapv-restore")).toHaveCount(0);
  await expect(frame.locator(".aapv-empty")).toHaveCount(0);

  const cards = frame.locator(".aapv-product-card");
  await expect(cards.first()).toBeVisible({ timeout: 15_000 });

  const imageStateForCard = (card) => {
    const image = card.querySelector("[data-role='product-image']");
    const fallback = card.querySelector("[data-role='product-image-fallback']");

    return {
      hasLoadedImage: Boolean(
        image && image.complete && image.naturalWidth > 0,
      ),
      hasBrokenImage: Boolean(
        image && image.complete && image.naturalWidth === 0,
      ),
      hasPendingImage: Boolean(image && !image.complete),
      hasFallback: Boolean(fallback),
    };
  };

  await expect
    .poll(async () => cards.first().evaluate(imageStateForCard), {
      message: "first visible product image loads or falls back",
      timeout: 15_000,
    })
    .toMatchObject({ hasBrokenImage: false, hasPendingImage: false });

  const imageStates = await cards.evaluateAll((cardNodes) =>
    cardNodes.map((card) => {
      const image = card.querySelector("[data-role='product-image']");
      const fallback = card.querySelector(
        "[data-role='product-image-fallback']",
      );

      return {
        hasLoadedImage: Boolean(
          image && image.complete && image.naturalWidth > 0,
        ),
        hasBrokenImage: Boolean(
          image && image.complete && image.naturalWidth === 0,
        ),
        hasPendingImage: Boolean(image && !image.complete),
        hasFallback: Boolean(fallback),
      };
    }),
  );

  expect(imageStates.length, "restored chat has product cards").toBeGreaterThan(
    0,
  );
  for (const imageState of imageStates) {
    expect(
      imageState.hasBrokenImage,
      "product card does not show a native broken image",
    ).toBe(false);
    expect(
      imageState.hasLoadedImage ||
        imageState.hasFallback ||
        imageState.hasPendingImage,
      "product card image loaded or used the designed fallback",
    ).toBe(true);
  }

  expect(imageFailures, "widget image loads do not violate iframe CSP").toEqual(
    [],
  );
});
