import { expect, test, type Page } from "@playwright/test";
import { readFileSync } from "node:fs";

const fixturePath = process.env.OWNER_WIDGET_QA_CONFIG;
if (!fixturePath) throw new Error("Private widget fixture required");
const fixture: { widget?: { fixture_origin: string; module_url: string; api_base: string; widget_token: string; simulated: boolean } } = JSON.parse(readFileSync(fixturePath, "utf8"));

declare global {
  interface Window {
    widgetQA?: {
      handle: { open(): void; close(): void; destroy(): void; updatePlacement(value: { hidden?: boolean; bottom?: number }): void };
      calls: { create: number; submit: number; events: string[]; cancel: number; clientIds: string[]; dispose: number };
      release?: () => void;
      remount?: () => void;
    };
  }
}

async function mountFixture(page: Page, scenario = "complete"): Promise<void> {
  await page.goto("/owner/login");
  await page.evaluate(async (mode) => {
    const moduleURL = "/assets/widget/v2/index.js";
    const { mount } = await import(moduleURL);
    const transportURL = "/assets/widget/v2/transport.js";
    const { TransportError, parseSSE } = await import(transportURL);
    const calls = { create: 0, submit: 0, events: [] as string[], cancel: 0, clientIds: [] as string[], dispose: 0 };
    let retryCount = 0;
    const conversation = { id: "conversation_fixture", status: "active", version: 0, expires_at: "2099-01-01T00:00:00Z" };
    const turn = { id: "turn_fixture", status: "queued", attempt: 1, generation: 0, error: null };
    const event = (id: string, type: string, payload: object) => ({ id, type, turn_id: turn.id, attempt: 1, generation: 1, payload });
    const transport = {
      async create() { calls.create += 1; if (mode === "create-denied") throw new TransportError("forbidden", 403); return conversation; },
      async read() { return { conversation, messages: [] }; },
      async submit(_id: string, _input: string, clientId: string) {
        calls.submit += 1; calls.clientIds.push(clientId);
        if (mode === "lost-submit" && calls.submit === 1) throw new Error("Synthetic connection loss");
        if (mode === "lost-body" && calls.submit === 1) throw new TransportError("invalid_response");
        if (mode === "late-submit" || mode === "late-second-submit" && calls.submit === 2) await new Promise<void>((resolve) => { window.widgetQA!.release = resolve; });
        return turn;
      },
      async *events(_id: string, _turn: unknown, cursor: string, signal: AbortSignal) {
        calls.events.push(cursor);
        if (mode === "retry") {
          if (retryCount === 0) {
            yield event("1", "text.delta", { text: "Original partial answer" });
            yield event("2", "turn.failed", { reason: "unavailable" });
          } else {
            yield { ...event("3", "text.delta", { text: "Explicit retry answer" }), attempt: 2, generation: 2 };
            yield { ...event("4", "turn.completed", { conversation_version: 1, citations: [] }), attempt: 2, generation: 2 };
          }
          return;
        }
        if (mode === "draft") {
          yield event("1", "text.delta", { text: "Synthetic answer. ".repeat(160) });
          await new Promise<void>((resolve) => { window.widgetQA!.release = resolve; signal.addEventListener("abort", () => resolve(), { once: true }); });
          if (signal.aborted) return;
          yield event("2", "text.delta", { text: "Retained latest text." });
          await new Promise<void>((resolve) => signal.addEventListener("abort", () => resolve(), { once: true }));
          return;
        }
        if (mode === "empty-eof") return;
        if (mode === "rate-limited" && calls.events.length === 1) throw new TransportError("rate_limited", 429, 2000);
        if (mode === "auth") {
          yield event("1", "text.delta", { text: "Retained partial answer" });
          throw new TransportError("unauthorized", 401);
        }
        if (mode === "cancel-race" && calls.events.length === 1) {
          yield event("1", "text.delta", { text: "Already " });
          await new Promise<void>((resolve) => signal.addEventListener("abort", () => resolve(), { once: true }));
          return;
        }
        if (mode === "generation-mismatch") {
          yield event("1", "text.delta", { text: "Retained partial answer" });
          yield { ...event("2", "text.delta", { text: " forbidden stale text" }), generation: 2 };
          return;
        }
        if (mode === "cancel-uncertain" && calls.events.length > 1) {
          yield event("2", "turn.cancelled", { reason: "cancelled" }); return;
        }
        if (mode === "pending" || mode === "cancel-uncertain") {
          yield event("1", "turn.started", {});
          await new Promise<void>((resolve) => signal.addEventListener("abort", () => resolve(), { once: true }));
          return;
        }
        if (mode === "mismatch") {
          yield event("1", "text.delta", { text: "Retained partial answer" });
          yield { ...event("2", "text.delta", { text: " forbidden stale text" }), attempt: 2 };
          return;
        }
        if (mode === "socket-failure" && calls.events.length === 1) {
          let pulled = false;
          const body = new ReadableStream<Uint8Array>({ pull(controller) {
            if (pulled) { controller.error(new TypeError("Synthetic socket failure")); return; }
            pulled = true;
            const first = event("1", "text.delta", { text: "Hola" });
            controller.enqueue(new TextEncoder().encode(`id: 1\nevent: text.delta\ndata: ${JSON.stringify(first)}\n\n`));
          } });
          yield* parseSSE(body, signal);
          return;
        }
        if (mode === "reconnect" && calls.events.length === 1) {
          yield event("1", "text.delta", { text: "Hola" });
          return;
        }
        if (mode === "cancel-race") {
          yield event("2", "text.delta", { text: "complete" });
        } else if (mode === "reconnect" || mode === "socket-failure") {
          yield event("1", "text.delta", { text: "Hola" });
          yield event("2", "text.delta", { text: "." });
        } else {
          yield event("1", "text.delta", { text: mode === "cards" ? "<img src=x onerror=alert(1)>" : "Synthetic answer" });
        }
        const citations = mode === "cards" ? Array.from({ length: 6 }, (_, index) => ({
          title: `Synthetic product ${index + 1}`,
          url: index === 0 ? "javascript:alert(1)" : `https://example.test/products/${index}`,
          price: index === 0 ? "0" : null, currency: index === 0 ? "USD" : null, in_stock: false,
        })) : [];
        yield event("3", "turn.completed", { conversation_version: 1, citations });
      },
      async cancel() {
        calls.cancel += 1;
        if (mode === "cancel-uncertain") throw new TransportError("invalid_response");
        return { ...turn, status: mode === "cancel-race" ? "completed" : "cancelled", generation: 1 };
      },
      async retry() { retryCount++; return { ...turn, attempt: 2, generation: 1 }; },
      dispose() { calls.dispose += 1; },
    };
    const container = document.createElement("div");
    container.id = "qa-widget";
    document.body.append(container);
    const handle = mount(container, { transport, locale: "en", presentation: "floating", title: "Store assistant" });
    window.widgetQA = { handle, calls, remount() {
      window.widgetQA!.handle = mount(container, { transport: { ...transport }, locale: "en", presentation: "floating", title: "Store assistant" });
    } };
  }, scenario);
}

async function send(page: Page): Promise<void> {
  const widget = page.locator("#qa-widget");
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  await widget.getByRole("textbox", { name: "Message", exact: true }).fill("Synthetic question");
  await widget.getByRole("button", { name: "Send", exact: true }).click();
}

test("SSE parsing preserves split UTF-8, CRLF frames and exact bigint cursor strings", async ({ page }) => {
  await page.goto("/owner/login");
  const result = await page.evaluate(async () => {
    const moduleURL = "/assets/widget/v2/transport.js";
    const { parseSSE } = await import(moduleURL);
    const id = "9223372036854775806";
    const source = `: heartbeat\r\nid: ${id}\r\nevent: text.delta\r\ndata: {"id":${id},"type":"text.delta","turn_id":"t","attempt":1,"generation":1,"payload":{"text":"¡Hola!"}}\r\n\r\n`;
    const bytes = new TextEncoder().encode(source);
    const body = new ReadableStream<Uint8Array>({ start(controller) { for (const byte of bytes) controller.enqueue(new Uint8Array([byte])); controller.close(); } });
    const events = [];
    for await (const event of parseSSE(body)) events.push({ id: event.id, text: event.payload.text });
    return events;
  });
  expect(result).toEqual([{ id: "9223372036854775806", text: "¡Hola!" }]);
});

test("malformed and oversized SSE fail closed; retry delay stays bounded", async ({ page }) => {
  await page.goto("/owner/login");
  const result = await page.evaluate(async () => {
    const moduleURL = "/assets/widget/v2/transport.js";
    const { parseSSE, retryDelay } = await import(moduleURL);
    const rejected = [];
    for (const source of ['id: 1\nevent: text.delta\ndata: {invalid}\n\n', `data: ${"x".repeat(70_000)}\n\n`]) {
      const body = new ReadableStream<Uint8Array>({ start(controller) { controller.enqueue(new TextEncoder().encode(source)); controller.close(); } });
      try { for await (const _event of parseSSE(body)) { /* consume */ } rejected.push(false); }
      catch { rejected.push(true); }
    }
    return { rejected, lower: retryDelay(0, 5000, () => 0), upper: retryDelay(99, null, () => 1) };
  });
  expect(result.rejected).toEqual([true, true]);
  expect(result.lower).toBeGreaterThanOrEqual(5000);
  expect(result.upper).toBeLessThanOrEqual(120_000);
});

test("normal EOF reconnects with its cursor and deduplicates without another submit", async ({ page }) => {
  await mountFixture(page, "reconnect");
  await send(page);
  await expect(page.locator("#qa-widget").getByText("Hola.", { exact: true })).toBeVisible();
  const calls = await page.evaluate(() => window.widgetQA!.calls);
  expect(calls.submit).toBe(1);
  expect(calls.events).toEqual(["0", "1"]);
});

test("socket failure reconnects from the last complete cursor without another submit", async ({ page }) => {
  await mountFixture(page, "socket-failure");
  await send(page);
  await expect(page.locator("#qa-widget").getByText("Hola.", { exact: true })).toBeVisible();
  const calls = await page.evaluate(() => window.widgetQA!.calls);
  expect(calls.submit).toBe(1);
  expect(calls.events).toEqual(["0", "1"]);
});

test("persisted pagehide preserves a detached public mount without automatic inference", async ({ page }) => {
  await mountFixture(page, "pending");
  await send(page);
  await expect(page.locator("#qa-widget").getByRole("button", { name: "Stop", exact: true })).toBeVisible();
  await page.evaluate(() => {
    window.dispatchEvent(new PageTransitionEvent("pagehide", { persisted: true }));
    window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true }));
  });
  const widget = page.locator("#qa-widget");
  await expect(widget.getByRole("button", { name: "Open assistant", exact: true })).toBeVisible();
  const calls = await page.evaluate(() => window.widgetQA!.calls);
  expect(calls.create).toBe(1); expect(calls.submit).toBe(1);
  expect(calls.dispose).toBe(0); expect(calls.cancel).toBe(0); expect(calls.events).toEqual(["0"]);
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  await expect.poll(() => page.evaluate(() => window.widgetQA!.calls.events.length)).toBe(2);
  expect(await page.evaluate(() => window.widgetQA!.calls.submit)).toBe(1);
});

test("cached navigation reconciles a pending second message with its original ID", async ({ page }) => {
  await mountFixture(page, "late-second-submit"); await send(page);
  const widget = page.locator("#qa-widget");
  await expect(widget.getByText("Response complete", { exact: true })).toBeVisible();
  await widget.getByRole("textbox", { name: "Message", exact: true }).fill("Second synthetic question");
  await widget.getByRole("button", { name: "Send", exact: true }).click();
  await expect.poll(() => page.evaluate(() => window.widgetQA!.calls.submit)).toBe(2);
  await page.evaluate(() => {
    window.dispatchEvent(new PageTransitionEvent("pagehide", { persisted: true }));
    window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true }));
    window.widgetQA!.release!();
  });
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  await expect(widget.getByRole("button", { name: "Reconcile message", exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.submit)).toBe(2);
  await widget.getByRole("button", { name: "Reconcile message", exact: true }).click();
  await expect.poll(() => page.evaluate(() => window.widgetQA!.calls.submit)).toBe(3);
  expect(await page.evaluate(() => { const ids=window.widgetQA!.calls.clientIds; return ids[1]===ids[2]; })).toBe(true);
});

test("empty welcome starts at the top on a short viewport and resize", async ({ page }) => {
  await page.setViewportSize({ width: 375, height: 430 });
  await mountFixture(page);
  const widget = page.locator("#qa-widget");
  await expect(widget.locator(".widget-panel")).toHaveCSS("position", "fixed");
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  const transcript = widget.locator(".widget-transcript");
  await expect.poll(() => transcript.evaluate(element => element.scrollTop)).toBe(0);
  const welcome = await widget.locator(".widget-welcome h3").boundingBox();
  expect(welcome!.y).toBeGreaterThanOrEqual((await transcript.boundingBox())!.y);
  await page.setViewportSize({ width: 390, height: 844 });
  await page.setViewportSize({ width: 375, height: 430 });
  await expect.poll(() => transcript.evaluate(element => element.scrollTop)).toBe(0);
  expect(await page.evaluate(() => window.widgetQA!.calls.create)).toBe(0);
});

test("a create denial leaves no blank assistant speaker above the recovery state", async ({ page }) => {
  await mountFixture(page, "create-denied"); await send(page);
  const widget = page.locator("#qa-widget");
  await expect(widget.getByText("Conversation unavailable", { exact: true })).toBeVisible();
  await expect(widget.locator(".widget-message--assistant")).toBeHidden();
  await expect(widget.getByText("Synthetic question", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.submit)).toBe(0);
});

test("reduced motion, resized text and host hiding preserve a usable modal and draft", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await page.emulateMedia({ reducedMotion: "reduce" });
  await mountFixture(page);
  const widget = page.locator("#qa-widget");
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  const panel = widget.getByRole("dialog", { name: "Store assistant", exact: true });
  await expect(panel).toHaveCSS("animation-name", "none");
  await expect(widget.getByRole("status")).toHaveAttribute("aria-live", "polite");
  await expect(widget.getByRole("status")).toHaveAttribute("aria-atomic", "true");
  await panel.evaluate(node => {
    for (const text of node.querySelectorAll<HTMLElement>("h2, h3, p, button, textarea")) text.style.fontSize = `${parseFloat(getComputedStyle(text).fontSize) * 1.25}px`;
  });
  const input = widget.getByRole("textbox", { name: "Message", exact: true });
  await input.fill("Unsent accessible draft");
  await page.setViewportSize({ width: 390, height: 500 });
  await widget.getByRole("button", { name: "Send", exact: true }).scrollIntoViewIfNeeded();
  expect((await widget.getByRole("button", { name: "Send", exact: true }).boundingBox())!.y).toBeGreaterThanOrEqual(0);
  const sendBox = (await widget.getByRole("button", { name: "Send", exact: true }).boundingBox())!;
  expect(sendBox.y + sendBox.height).toBeLessThanOrEqual(501);
  expect(await panel.evaluate(node => node.scrollWidth <= node.clientWidth + 1)).toBe(true);
  await page.evaluate(() => window.widgetQA!.handle.updatePlacement({ hidden: true }));
  await expect(panel).toBeHidden();
  await page.getByLabel("Email address", { exact: true }).focus();
  await expect(page.getByLabel("Email address", { exact: true })).toBeFocused();
  await page.evaluate(() => window.widgetQA!.handle.updatePlacement({ hidden: false }));
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  await expect(input).toHaveValue("Unsent accessible draft");
  expect(await page.evaluate(() => window.widgetQA!.calls.create)).toBe(0);
});

test("shrinking a pinned transcript keeps the latest response visible", async ({ page }) => {
  await mountFixture(page); await send(page);
  const widget = page.locator("#qa-widget");
  await expect(widget.getByText("Response complete", { exact: true })).toBeVisible();
  await page.setViewportSize({ width: 375, height: 430 });
  await expect.poll(() => widget.locator(".widget-transcript").evaluate(element => element.scrollHeight-element.scrollTop-element.clientHeight)).toBeLessThan(2);
});

test("lost submit stays uncertain until explicit same-ID reconciliation", async ({ page }) => {
  await mountFixture(page, "lost-submit");
  await send(page);
  const reconcile = page.locator("#qa-widget").getByRole("button", { name: "Reconcile message", exact: true });
  await expect(reconcile).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.submit)).toBe(1);
  await reconcile.click();
  await expect(page.locator("#qa-widget").getByText("Synthetic answer", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => {
    const ids = window.widgetQA!.calls.clientIds;
    return ids.length === 2 && ids[0] === ids[1];
  })).toBe(true);
});

test("an accepted submit with a lost or malformed receipt also keeps explicit same-ID reconciliation", async ({ page }) => {
  await mountFixture(page, "lost-body");
  await send(page);
  const widget = page.locator("#qa-widget");
  await expect(widget.getByRole("button", { name: "Reconcile message", exact: true })).toBeVisible();
  await expect(widget.getByText("Synthetic question", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.submit)).toBe(1);
  await widget.getByRole("button", { name: "Reconcile message", exact: true }).click();
  await expect(widget.getByText("Response complete", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.clientIds[0] === window.widgetQA!.calls.clientIds[1])).toBe(true);
});

test("a lost cancellation receipt does not claim stopped; explicit replay confirms the outcome", async ({ page }) => {
  await mountFixture(page, "cancel-uncertain");
  await send(page);
  const widget = page.locator("#qa-widget");
  await widget.getByRole("button", { name: "Stop", exact: true }).click();
  await expect(widget.getByText(/The connection was interrupted/)).toBeVisible();
  await expect(widget.getByText("Response stopped", { exact: true })).toBeHidden();
  await widget.getByRole("button", { name: "Reconnect response", exact: true }).click();
  await expect(widget.getByText("Response stopped", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.cancel)).toBe(1);
});

test("suggestions fill and focus the composer without creating or sending a conversation", async ({ page }) => {
  await mountFixture(page);
  const widget = page.locator("#qa-widget");
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  await widget.getByRole("button", { name: "Help me find a product", exact: true }).click();
  await expect(widget.getByRole("textbox", { name: "Message", exact: true })).toHaveValue("Help me find a product");
  await expect(widget.getByRole("textbox", { name: "Message", exact: true })).toBeFocused();
  const calls = await page.evaluate(() => window.widgetQA!.calls);
  expect(calls.create).toBe(0); expect(calls.submit).toBe(0);
});

test("retry is explicit, accepts the new claim generation and preserves the old partial answer", async ({ page }) => {
  await mountFixture(page, "retry");
  await send(page);
  const widget = page.locator("#qa-widget");
  await expect(widget.getByText("Original partial answer", { exact: true })).toBeVisible();
  await widget.getByRole("button", { name: "Retry response", exact: true }).click();
  await expect(widget.getByText("Explicit retry answer", { exact: true })).toBeVisible();
  await expect(widget.getByText("Original partial answer", { exact: true })).toBeVisible();
  await expect(widget.getByText("Response complete", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.submit)).toBe(1);
  expect(await page.evaluate(() => window.widgetQA!.calls.events)).toEqual(["0", "0"]);
});

test("attempt mismatch retains partial output and rejects stale text", async ({ page }) => {
  await mountFixture(page, "mismatch");
  await send(page);
  await expect(page.locator("#qa-widget").getByText("Retained partial answer", { exact: true })).toBeVisible();
  await expect(page.locator("#qa-widget").getByText(/forbidden stale text/)).toHaveCount(0);
  await expect(page.locator("#qa-widget").getByRole("button", { name: "Start new conversation", exact: true })).toBeVisible();
});

test("claim generation binds once and a later generation cannot replace the answer", async ({ page }) => {
  await mountFixture(page, "generation-mismatch");
  await send(page);
  await expect(page.locator("#qa-widget").getByText("Retained partial answer", { exact: true })).toBeVisible();
  await expect(page.locator("#qa-widget").getByText(/forbidden stale text/)).toHaveCount(0);
  await expect(page.locator("#qa-widget").getByRole("button", { name: "Start new conversation", exact: true })).toBeVisible();
});

test("auth denial stops reconnecting and retains the partial answer", async ({ page }) => {
  await mountFixture(page, "auth");
  await send(page);
  await expect(page.locator("#qa-widget").getByText(/Access could not be verified/)).toBeVisible();
  await expect(page.locator("#qa-widget").getByText("Retained partial answer", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.events.length)).toBe(1);
  await expect(page.locator("#qa-widget").getByRole("button", { name: "Reconnect response", exact: true })).toBeHidden();
});

test("Retry-After is honored without resubmitting a turn", async ({ page }) => {
  await page.clock.install();
  await page.clock.pauseAt(new Date(Date.now() + 1000));
  await mountFixture(page, "rate-limited");
  await send(page);
  await expect(page.locator("#qa-widget").getByText("Reconnecting to the response…", { exact: true })).toBeVisible();
  await page.clock.runFor(1900);
  expect(await page.evaluate(() => window.widgetQA!.calls.events.length)).toBe(1);
  await page.clock.runFor(200);
  await expect(page.locator("#qa-widget").getByText("Response complete", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.submit)).toBe(1);
});

test("repeated empty EOF reaches a finite pause and keeps inference submission singular", async ({ page }) => {
  await page.clock.install();
  await page.clock.pauseAt(new Date(Date.now() + 1000));
  await mountFixture(page, "empty-eof");
  await send(page);
  await expect(page.locator("#qa-widget").getByText("Reconnecting to the response…", { exact: true })).toBeVisible();
  await page.clock.runFor(120000);
  await expect(page.locator("#qa-widget").getByText(/Reconnection has paused/)).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.events.length)).toBe(8);
  expect(await page.evaluate(() => window.widgetQA!.calls.submit)).toBe(1);
});

test("destroy fences a late submit receipt and never opens its stream", async ({ page }) => {
  await mountFixture(page, "late-submit");
  await send(page);
  await expect.poll(() => page.evaluate(() => typeof window.widgetQA!.release)).toBe("function");
  await page.evaluate(() => { window.widgetQA!.handle.destroy(); window.widgetQA!.release!(); });
  await expect(page.locator("#qa-widget")).toBeEmpty();
  expect(await page.evaluate(() => window.widgetQA!.calls.events.length)).toBe(0);
});

test("remount disposes the old authority and transcript without cancelling inference", async ({ page }) => {
  await mountFixture(page, "pending");
  await send(page);
  await expect(page.locator("#qa-widget").getByRole("button", { name: "Stop", exact: true })).toBeVisible();
  await page.evaluate(() => window.widgetQA!.remount!());
  await expect(page.locator("#qa-widget").getByRole("button", { name: "Open assistant", exact: true })).toHaveCount(1);
  await expect(page.locator("#qa-widget").getByText("Synthetic question", { exact: true })).toHaveCount(0);
  expect(await page.evaluate(() => window.widgetQA!.calls.dispose)).toBe(1);
  expect(await page.evaluate(() => window.widgetQA!.calls.cancel)).toBe(0);
});

test("completed response wins a Stop race and replays rather than reporting a false cancellation", async ({ page }) => {
  await mountFixture(page, "cancel-race");
  await send(page);
  await expect(page.locator("#qa-widget").getByText("Already", { exact: true })).toBeVisible();
  await page.locator("#qa-widget").getByRole("button", { name: "Stop", exact: true }).click();
  await expect(page.locator("#qa-widget").getByText("Already complete", { exact: true })).toBeVisible();
  await expect(page.locator("#qa-widget").getByText("Response complete", { exact: true })).toBeVisible();
  await expect(page.locator("#qa-widget").getByText("Response stopped", { exact: true })).toBeHidden();
});

test("close detaches without cancellation; explicit Stop cancels and destroy cleans up", async ({ page }) => {
  await mountFixture(page, "pending");
  await send(page);
  await expect(page.locator("#qa-widget").getByRole("button", { name: "Stop", exact: true })).toBeVisible();
  await page.locator("#qa-widget").getByRole("button", { name: "Close assistant", exact: true }).click();
  expect(await page.evaluate(() => window.widgetQA!.calls.cancel)).toBe(0);
  await page.locator("#qa-widget").getByRole("button", { name: "Open assistant", exact: true }).click();
  await page.locator("#qa-widget").getByRole("button", { name: "Stop", exact: true }).click();
  await expect(page.locator("#qa-widget").getByText("Response stopped", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.widgetQA!.calls.cancel)).toBe(1);
  await page.evaluate(() => window.widgetQA!.handle.destroy());
  expect(await page.locator("#qa-widget").evaluate((element) => element.childElementCount)).toBe(0);
  expect(await page.evaluate(() => window.widgetQA!.calls.dispose)).toBe(1);
});

test("safe cards retain zero and false facts, cap five cards and never render answer HTML", async ({ page }) => {
  await mountFixture(page, "cards");
  await send(page);
  const widget = page.locator("#qa-widget");
  await expect(widget.getByText("<img src=x onerror=alert(1)>", { exact: true })).toBeVisible();
  await expect(widget.getByText("USD 0", { exact: true })).toBeVisible();
  await expect(widget.getByText("Out of stock", { exact: true })).toHaveCount(5);
  await expect(widget.locator("[data-product-card]")).toHaveCount(5);
  await expect(widget.locator('a[href^="javascript:"]')).toHaveCount(0);
  await expect(widget.getByRole("button", { name: /cart|checkout/i })).toHaveCount(0);
});

test("phone sheet traps focus, restores launcher focus and honors host-hidden placement", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await mountFixture(page);
  const widget = page.locator("#qa-widget");
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  await expect(widget.getByRole("dialog", { name: "Store assistant" })).toBeVisible();
  for (let step = 0; step < 8; step++) {
    await page.keyboard.press("Tab");
    expect(await widget.evaluate((container) => {
      const shadow = container.firstElementChild!.shadowRoot!;
      return shadow.querySelector("dialog")!.contains(shadow.activeElement);
    })).toBe(true);
  }
  await page.keyboard.press("Escape");
  await expect(widget.getByRole("button", { name: "Open assistant", exact: true })).toBeFocused();
  await page.evaluate(() => window.widgetQA!.handle.updatePlacement({ hidden: true }));
  await expect(widget.getByRole("button", { name: "Open assistant", exact: true })).toBeHidden();
});

test("token updates preserve the composer draft, selection and transcript reading position", async ({ page }) => {
  await mountFixture(page, "draft");
  await send(page);
  const widget = page.locator("#qa-widget");
  await expect.poll(() => page.evaluate(() => typeof window.widgetQA!.release)).toBe("function");
  const input = widget.getByRole("textbox", { name: "Message", exact: true });
  await input.fill("A draft for the next question");
  await input.evaluate((element: HTMLTextAreaElement) => element.setSelectionRange(2, 7));
  await widget.locator(".widget-transcript").evaluate((element) => { element.scrollTop = 0; element.dispatchEvent(new Event("scroll")); });
  await page.evaluate(() => window.widgetQA!.release!());
  await expect(widget.getByText(/Retained latest text/)).toBeVisible();
  await expect(input).toHaveValue("A draft for the next question");
  expect(await input.evaluate((element: HTMLTextAreaElement) => [element.selectionStart, element.selectionEnd])).toEqual([2, 7]);
  expect(await widget.locator(".widget-transcript").evaluate((element) => element.scrollTop)).toBe(0);
  await expect(widget.getByRole("button", { name: "Jump to latest response", exact: true })).toBeVisible();
  await widget.getByRole("button", { name: "Close assistant", exact: true }).click();
  await widget.getByRole("button", { name: "Open assistant", exact: true }).click();
  expect(await widget.locator(".widget-transcript").evaluate(element => element.scrollTop)).toBe(0);
});

test("public adapter crosses native CORS with memory-only key/capability and no cookies", async ({ page, context }) => {
  test.skip(!fixture.widget, "Native public fixture unavailable");
  const config = fixture.widget!;
  expect(config.simulated).toBe(true);
  await context.addCookies([{ name: "qa_private_cookie", value: "synthetic_private_cookie", url: new URL(config.api_base).origin }]);
  const observed: Promise<{ method: string; path: string; origin: string | undefined; auth: boolean; capability: boolean; cookie: boolean }>[] = [];
  const stylesheetCookies: Promise<boolean>[] = [];
  page.on("request", (request) => {
    if (request.url() === new URL("./widget.css", config.module_url).href) {
      stylesheetCookies.push(request.allHeaders().then((headers) => !!headers.cookie));
    }
    if (request.url().startsWith(config.api_base)) observed.push(request.allHeaders().then((headers) => ({
      method: request.method(), path: new URL(request.url()).pathname, origin: headers.origin,
      auth: !!headers.authorization, capability: !!headers["x-conversation-capability"], cookie: !!headers.cookie,
    })));
  });
  await page.goto(config.fixture_origin);
  await page.evaluate(async ({ moduleURL, apiBase, widgetToken }) => {
    const { mount, createPublicTransport } = await import(moduleURL);
    mount(document.querySelector("#public-widget"), { transport: createPublicTransport({ baseURL: apiBase, widgetKey: widgetToken }), locale: "es", presentation: "floating" });
  }, { moduleURL: config.module_url, apiBase: config.api_base, widgetToken: config.widget_token });
  const widget = page.locator("#public-widget");
  await widget.getByRole("button", { name: "Abrir asistente", exact: true }).click();
  expect(observed.length).toBe(0);
  await widget.getByRole("textbox", { name: "Mensaje", exact: true }).fill("Busco un producto sintético");
  await widget.getByRole("button", { name: "Enviar", exact: true }).click();
  await expect(widget.getByText("Respuesta sintética del catálogo.", { exact: true })).toBeVisible();
  await expect(widget.getByText("Respuesta completa", { exact: true })).toBeVisible();
  await expect(widget.locator('a[href="http://localhost:3001/ve/es/products/codex-ve-browser-fixture"]')).toBeVisible();
  const requests = (await Promise.all(observed)).filter((request) => request.method !== "OPTIONS");
  expect(requests.length).toBeGreaterThanOrEqual(3);
  expect(await Promise.all(stylesheetCookies)).toEqual([false]);
  expect(requests.every((request) => request.origin === config.fixture_origin && request.auth && !request.cookie)).toBe(true);
  expect(requests.find((request) => request.path.endsWith("/conversations"))?.capability).toBe(false);
  expect(requests.filter((request) => !request.path.endsWith("/conversations")).every((request) => request.capability)).toBe(true);
  expect(await page.evaluate((token) => {
    const persisted = [...Object.values(localStorage), ...Object.values(sessionStorage)].some((value) => value.includes(token));
    return !persisted && !document.documentElement.outerHTML.includes(token);
  }, config.widget_token)).toBe(true);
});
