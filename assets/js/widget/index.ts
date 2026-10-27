import { copy } from "./locales.js";
import { placementController } from "./placement.js";
import { active, applyEvent, initialState, liveTurn } from "./state.js";
import { conversationDTO, retryDelay, TransportError, turnDTO, validCursor } from "./transport.js";
import type { MountOptions, Turn, WidgetHandle, WidgetState } from "./types.js";
import { createView } from "./view.js";

export type { MountOptions, WidgetHandle, Transport, Placement } from "./types.js";
export { createPublicTransport } from "./public_transport.js";
const mounts = new WeakMap<HTMLElement, WidgetHandle>();

/** Each mount is a fresh, memory-only conversation boundary. Destroy before changing authority. */
export function mount(container: HTMLElement, options: MountOptions): WidgetHandle {
  if (!(container instanceof HTMLElement)) throw new Error("A widget container is required");
  mounts.get(container)?.destroy();
  const transport = options.transport;
  const presentation = options.presentation ?? "floating";
  const c = copy[options.locale === "en" ? "en" : "es"];
  const host = document.createElement("div"); host.className = "ve-assistant-widget";
  host.dataset.presentation = presentation;
  const root = host.attachShadow({ mode: "open" });
  container.append(host);
  let state = initialState(), destroyed = false, opened = presentation === "embedded", epoch = 0, streamEpoch = 0;
  let reader: AbortController | null = null;
  let retryKey: string | null = null;
  const requests = new Set<AbortController>();
  const timers = new Map<ReturnType<typeof setTimeout>, () => void>();
  const id = () => crypto.randomUUID().replace(/-/g, "_");
  const current = (value: number) => !destroyed && value === epoch;
  const render = () => { if (!destroyed) view.render(state); };
  const controller = () => { const result = new AbortController(); requests.add(result); return result; };
  const release = (value: AbortController) => { value.abort(); requests.delete(value); };
  function detach() {
    streamEpoch++;
    reader?.abort(); reader = null;
    for (const [timer, resolve] of timers) { clearTimeout(timer); resolve(); }
    timers.clear();
  }
  function abortAll() { detach(); for (const request of requests) request.abort(); requests.clear(); }
  function problem(error: unknown): WidgetState["problem"] {
    if (!(error instanceof TransportError)) return "connection";
    if ([401, 403].includes(error.status)) return "auth";
    if (error.status === 410) return "expired";
    if (error.status === 409 || error.code === "changed_response") return "changed";
    if (["invalid_stream", "invalid_response"].includes(error.code)) return "invalid";
    if ([400, 404, 413].includes(error.status)) return "invalid";
    return "connection";
  }
  function fail(error: unknown, uncertain = false) {
    const category = problem(error);
    if (uncertain && (category === "connection" || error instanceof TransportError && error.code === "invalid_response")) {
      state.phase = "uncertain"; state.problem = "uncertain";
    } else {
      state.problem = category;
      state.phase = ["auth", "expired", "changed", "invalid"].includes(category) ? "blocked" : "failed";
    }
    state.tool = ""; render();
  }
  function pause(milliseconds: number, signal: AbortSignal): Promise<void> {
    return new Promise((resolve) => {
      const finish = () => { clearTimeout(timer); timers.delete(timer); signal.removeEventListener("abort", finish); resolve(); };
      const timer = setTimeout(finish, milliseconds); timers.set(timer, finish);
      signal.addEventListener("abort", finish, { once: true });
      if (signal.aborted) finish();
    });
  }
  async function connect() {
    if (destroyed || !opened || !state.conversation || !liveTurn(state) || reader) return;
    const request = new AbortController(); reader = request;
    const version = epoch, streamVersion = ++streamEpoch;
    const conversation = state.conversation, turn = state.turn!;
    let failures = 0, attempts = 0;
    const valid = () => current(version) && streamEpoch === streamVersion && !request.signal.aborted;
    try {
      while (valid() && liveTurn(state)) {
        attempts++;
        let delay: number | null = null;
        try {
          state.phase = failures ? "reconnecting" : "streaming"; state.problem = ""; render();
          let received = false;
          for await (const event of transport.events(conversation.id, turn, state.cursor, request.signal)) {
            if (!valid()) return;
            if (!validCursor(event.id)) throw new TransportError("invalid_stream");
            try { received = applyEvent(state, event) || received; }
            catch (error) { throw new TransportError(error instanceof Error && error.message === "Changed response" ? "changed_response" : "invalid_stream"); }
            render();
            if (!liveTurn(state)) return;
          }
          if (!valid() || !liveTurn(state)) return;
          // Healthy EOF is a replay reconnect, never a mutation or a new turn.
          failures = received ? 1 : failures + 1;
          delay = retryDelay(failures - 1);
        } catch (error) {
          if (!valid()) return;
          const category = problem(error);
          if (["auth", "expired", "changed", "invalid"].includes(category)) { fail(error); return; }
          failures++;
          delay = retryDelay(failures - 1, error instanceof TransportError ? error.retryAfter : null);
        }
        if (attempts >= 8) { state.phase = "failed"; state.problem = "limit"; render(); return; }
        state.phase = "reconnecting"; render();
        await pause(delay ?? 500, request.signal);
      }
    } finally {
      request.abort();
      if (reader === request) reader = null;
    }
  }
  async function startNewConversation(): Promise<void> {
    if (destroyed) return;
    const version = ++epoch; abortAll(); retryKey = null;
    state = initialState(); state.phase = "creating"; render();
    const request = controller();
    try {
      const conversation = conversationDTO(await transport.create(request.signal));
      if (!current(version)) return;
      state.conversation = conversation; state.phase = "ready"; view.clearInput(); render();
    } catch (error) { if (current(version)) fail(error); }
    finally { release(request); }
  }
  async function submitPending() {
    if (!state.conversation || !state.pending || destroyed) return;
    const version = epoch, pending = state.pending, conversation = state.conversation;
    const request = controller(); state.phase = "submitting"; state.problem = ""; render();
    try {
      const turn = turnDTO(await transport.submit(conversation.id, pending.input, pending.clientId, request.signal));
      if (!current(version)) return;
      state.turn = turn; state.cursor = "0"; state.boundGeneration = null;
      if (["completed", "failed", "cancelled"].includes(turn.status)) {
        // An idempotent reconcile may return a terminal turn. Replay its partial/final facts.
        state.turn = { ...turn, status: "running" };
      }
      state.phase = "streaming"; render(); void connect();
    } catch (error) { if (current(version)) fail(error, true); }
    finally { release(request); }
  }
  async function send(input: string) {
    if (destroyed || active(state) || liveTurn(state) || ["blocked", "uncertain"].includes(state.phase) || (options.requireStart && !state.conversation)) return;
    if (!input.trim() || Array.from(input).length > 1500 || new TextEncoder().encode(input).length > 8000 || state.messages.length >= 200) return;
    const version = epoch;
    state.canRetry = false; retryKey = null;
    state.turn = null; state.boundGeneration = null; state.cursor = "0";
    state.pending = { input, clientId: id() };
    state.messages.push({ id: `${state.pending.clientId}_user`, role: "user", text: input, citations: [] }, { id: `${state.pending.clientId}_assistant`, role: "assistant", text: "", citations: [] });
    view.clearInput();
    if (!state.conversation) {
      const request = controller(); state.phase = "creating"; render();
      try {
        const conversation = conversationDTO(await transport.create(request.signal));
        if (!current(version)) return;
        state.conversation = conversation;
      } catch (error) { if (current(version)) fail(error); return; }
      finally { release(request); }
    }
    if (current(version)) await submitPending();
  }
  async function stop() {
    if (!state.conversation || !state.turn || !liveTurn(state) || destroyed || state.phase === "submitting") return;
    const version = epoch, conversation = state.conversation, turn = state.turn;
    // Fence late deltas before awaiting cancellation. Closing alone never comes here.
    detach();
    const request = controller(); state.phase = "submitting"; render();
    try {
      const result = turnDTO(await transport.cancel(conversation.id, turn, request.signal));
      if (!current(version) || state.turn?.id !== turn.id || state.turn.attempt !== turn.attempt) return;
      if (result.status === "completed") {
        state.turn = { ...result, status: "running" }; state.phase = "streaming"; render(); void connect();
      } else if (result.status === "cancelled" || result.status === "failed") {
        state.turn = result; state.phase = result.status === "cancelled" ? "cancelled" : "failed"; state.pending = null; state.canRetry = true; state.tool = ""; render();
      } else { state.turn = result; state.phase = "streaming"; render(); void connect(); }
    } catch (error) {
      if (current(version)) fail(error instanceof TransportError && error.code === "invalid_response" ? new TransportError("request_failed") : error);
    }
    finally { release(request); }
  }
  async function retry() {
    if (!state.conversation || !state.turn || !state.canRetry || active(state) || destroyed) return;
    const version = epoch, conversation = state.conversation, previous = state.turn;
    retryKey ??= id();
    const request = controller(); state.phase = "submitting"; state.problem = ""; render();
    try {
      const next = turnDTO(await transport.retry(conversation.id, previous, retryKey, request.signal));
      if (!current(version)) return;
      if (next.id !== previous.id || next.attempt <= previous.attempt) throw new TransportError("changed_response");
      state.turn = ["completed", "failed", "cancelled"].includes(next.status) ? { ...next, status: "running" } : next;
      state.cursor = "0"; state.boundGeneration = null; state.canRetry = false; retryKey = null;
      const answer = state.messages[state.messages.length - 1];
      // Keep the old partial answer as a separate visible attempt.
      if (answer?.role === "assistant" && answer.text) state.messages.push({ id: `${next.id}_${next.attempt}`, role: "assistant", text: "", citations: [] });
      state.phase = "streaming"; render(); void connect();
    } catch (error) {
      if (current(version)) fail(error instanceof TransportError && error.code === "invalid_response" ? new TransportError("request_failed") : error);
    }
    finally { release(request); }
  }
  function open() {
    if (destroyed || host.hidden) return;
    opened = true; view.open();
    if (liveTurn(state) && state.phase !== "blocked") void connect();
  }
  function close() { if (destroyed) return; opened = false; detach(); view.close(); }
  const view = createView(host, root, c, (options.title || c.title).slice(0, 120), presentation, options.requireStart === true, {
    send: (input) => { void send(input); }, stop: () => { void stop(); }, newConversation: () => { void startNewConversation(); },
    reconcile: () => { if (state.phase === "uncertain") void submitPending(); }, retry: () => { void retry(); },
    resume: () => { if (liveTurn(state) && state.phase === "failed") { state.problem = ""; void connect(); } }, close,
  });
  view.launcher.addEventListener("click", open);
  const placement = placementController(host, presentation, options.placement || {}, close);
  const onPageHide = (event: PageTransitionEvent) => {
    if (!event.persisted) { handle.destroy(); return; }
    // A cached document keeps its mount, but no live readers or mutations.
    // Returning Back leaves it closed until the visitor explicitly opens it.
    close(); epoch++; abortAll();
    if (state.phase === "creating") state = initialState();
    else if (state.phase === "submitting") {
      state.phase = state.turn ? "failed" : "uncertain";
      state.problem = state.turn ? "connection" : "uncertain";
    }
    render();
  };
  window.addEventListener("pagehide", onPageHide);
  const handle: WidgetHandle = {
    open, close, startNewConversation,
    updatePlacement(value) { if (!destroyed) { placement.update(value); if (presentation === "embedded" && !host.hidden) open(); } },
    destroy() {
      if (destroyed) return;
      destroyed = true; epoch++; abortAll();
      window.removeEventListener("pagehide", onPageHide); placement.destroy(); view.destroy();
      state = initialState(); retryKey = null;
      if (mounts.get(container) === handle) mounts.delete(container);
      try { transport.dispose(); } finally { host.remove(); }
    },
  };
  mounts.set(container, handle);
  render(); if (opened) view.open();
  return handle;
}
