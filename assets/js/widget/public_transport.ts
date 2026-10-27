import type { Transport, Turn } from "./types.js";
import { apiBase, checkedResponse, conversationDTO, jsonResponse, messagesDTO, parseSSE, pathId, request, TransportError, turnDTO, validCursor } from "./transport.js";

export function createPublicTransport(options: { baseURL: string; widgetKey: string }): Transport {
  const base = apiBase(options.baseURL);
  let key = options.widgetKey, capability = "", epoch = 0, disposed = false;
  if (!key || key.length > 4096) throw new TransportError("invalid_configuration");
  const headers = (json = true): Record<string, string> => {
    if (disposed) throw new TransportError("unauthorized", 401);
    return { Accept: json ? "application/json" : "text/event-stream", ...(json ? { "Content-Type": "application/json" } : {}), Authorization: `Bearer ${key}`, ...(capability ? { "X-Conversation-Capability": capability } : {}) };
  };
  const url = (id: string, suffix = "") => `${base.href}/${pathId(id)}${suffix}`;
  const json = async (target: string, method: string, signal: AbortSignal, body?: object) => jsonResponse(await request(target, { method, mode: "cors", credentials: "omit", headers: headers(), ...(body ? { body: JSON.stringify(body) } : {}) }, signal));
  return {
    async create(signal) {
      const current = ++epoch;
      capability = "";
      const data = await json(base.href, "POST", signal, {});
      if (disposed || current !== epoch || signal.aborted) throw new DOMException("Aborted", "AbortError");
      if (typeof data.capability !== "string" || data.capability.length < 16 || data.capability.length > 4096) throw new TransportError("invalid_response");
      const conversation = conversationDTO(data.conversation);
      capability = data.capability;
      return conversation;
    },
    async read(id, signal) { const data = await json(url(id), "GET", signal); return { conversation: conversationDTO(data.conversation), messages: messagesDTO(data.messages) }; },
    async submit(id, input, clientId, signal) { return turnDTO((await json(url(id, "/turns"), "POST", signal, { input, client_turn_id: clientId })).turn); },
    async *events(id, turn, cursor, signal) {
      if (!validCursor(cursor)) throw new TransportError("invalid_cursor");
      const target = new URL(url(id, `/turns/${pathId(turn.id)}/events`));
      target.search = new URLSearchParams({ cursor, attempt: String(turn.attempt) }).toString();
      const response = await checkedResponse(await request(target, { mode: "cors", credentials: "omit", headers: headers(false) }, signal));
      if (!response.body || !response.headers.get("Content-Type")?.toLowerCase().startsWith("text/event-stream")) throw new TransportError("invalid_stream");
      yield* parseSSE(response.body, signal);
    },
    async cancel(id, turn, signal) { return turnDTO((await json(url(id, `/turns/${pathId(turn.id)}/cancel`), "POST", signal, {})).turn); },
    async retry(id, turn, retryKey, signal) { return turnDTO((await json(url(id, `/turns/${pathId(turn.id)}/retry`), "POST", signal, { retry_key: retryKey })).turn); },
    dispose() { disposed = true; epoch++; key = ""; capability = ""; },
  };
}
