import type { ChatEvent, Conversation, Message, Turn } from "./types.js";

const eventTypes = new Set(["turn.started", "text.delta", "tool.started", "tool.completed", "turn.completed", "turn.failed", "turn.cancelled"]);
const maxCursor = "9223372036854775807";
export class TransportError extends Error {
  constructor(public readonly code: string, public readonly status = 0, public readonly retryAfter: number | null = null) {
    super("Assistant request could not be completed"); this.name = "TransportError";
  }
}
export function record(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
export function validCursor(value: unknown): value is string {
  return typeof value === "string" && /^(0|[1-9][0-9]{0,18})$/.test(value) && (value.length < 19 || value <= maxCursor);
}
function boundedString(value: unknown, max = 256): value is string { return typeof value === "string" && value.length > 0 && value.length <= max; }
function natural(value: unknown): value is number { return typeof value === "number" && Number.isSafeInteger(value) && value >= 0; }
export function conversationDTO(value: unknown): Conversation {
  if (!record(value) || !boundedString(value.id) || !boundedString(value.status, 32) || !boundedString(value.expires_at, 64) || !natural(value.version)) throw new TransportError("invalid_response");
  return { id: value.id, status: value.status, expires_at: value.expires_at, version: value.version };
}
export function turnDTO(value: unknown): Turn {
  if (!record(value) || !boundedString(value.id) || !["queued", "running", "completed", "failed", "cancelled"].includes(String(value.status)) || !natural(value.attempt) || value.attempt < 1 || value.attempt > 1001 || !natural(value.generation) || !(value.error === null || boundedString(value.error, 128))) throw new TransportError("invalid_response");
  return { id: value.id, status: value.status as Turn["status"], attempt: value.attempt, generation: value.generation, error: value.error as string | null };
}
export function messagesDTO(value: unknown): Message[] {
  if (!Array.isArray(value) || value.length > 200) throw new TransportError("invalid_response");
  return value.map((item) => {
    if (!record(item) || !["user", "assistant"].includes(String(item.role)) || !natural(item.sequence) || typeof item.text !== "string" || item.text.length > 262144) throw new TransportError("invalid_response");
    return { role: item.role as Message["role"], sequence: item.sequence, text: item.text };
  });
}
function eventDTO(value: unknown, id: string, type: string): ChatEvent {
  if (!record(value) || !validCursor(id) || !eventTypes.has(type) || value.type !== type || !boundedString(value.turn_id) || !natural(value.attempt) || value.attempt < 1 || value.attempt > 1001 || !natural(value.generation) || !record(value.payload)) throw new TransportError("invalid_stream");
  // JSON integer IDs may have already rounded. The SSE id field is authoritative.
  if (!(typeof value.id === "number" && Number.isInteger(value.id) && value.id === Number(id)) && value.id !== id) throw new TransportError("invalid_stream");
  return { id, type: type as ChatEvent["type"], turn_id: value.turn_id, attempt: value.attempt, generation: value.generation, payload: value.payload };
}

/** Streaming UTF-8 and CR/LF/CRLF decoding, with bounded lines, frames and lifetime bytes. */
export async function* parseSSE(body: ReadableStream<Uint8Array>, signal?: AbortSignal): AsyncGenerator<ChatEvent> {
  const reader = body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let buffer = "", id = "", type = "", data: string[] = [], frameSize = 0, total = 0, count = 0;
  let ended = false;
  const abort = () => { void reader.cancel().catch(() => undefined); };
  signal?.addEventListener("abort", abort, { once: true });
  function line(value: string): ChatEvent | null {
    frameSize += new TextEncoder().encode(value).length + 1;
    if (frameSize > 65536) throw new TransportError("invalid_stream");
    if (value === "") {
      let result: ChatEvent | null = null;
      if (data.length) {
        if (++count > 8192) throw new TransportError("invalid_stream");
        let parsed: unknown;
        try { parsed = JSON.parse(data.join("\n")); } catch { throw new TransportError("invalid_stream"); }
        result = eventDTO(parsed, id, type);
      }
      id = ""; type = ""; data = []; frameSize = 0;
      return result;
    }
    if (value.startsWith(":")) return null;
    const separator = value.indexOf(":");
    const field = separator < 0 ? value : value.slice(0, separator);
    let contents = separator < 0 ? "" : value.slice(separator + 1);
    if (contents.startsWith(" ")) contents = contents.slice(1);
    if (field === "id") { if (!validCursor(contents)) throw new TransportError("invalid_stream"); id = contents; }
    else if (field === "event") type = contents;
    else if (field === "data") data.push(contents);
    return null;
  }
  try {
    if (signal?.aborted) return;
    while (!signal?.aborted) {
      let idleTimer: ReturnType<typeof setTimeout>;
      const next = await Promise.race([
        reader.read(),
        new Promise<never>((_resolve, reject) => { idleTimer = setTimeout(() => { abort(); reject(new TransportError("stream_timeout")); }, 45000); }),
      ]).catch((error: unknown) => {
        throw error instanceof TransportError ? error : new TransportError("request_failed");
      }).finally(() => clearTimeout(idleTimer));
      if (signal?.aborted) return;
      if (next.done) { buffer += decoder.decode(); ended = true; }
      else {
        total += next.value.byteLength;
        if (total > 2097152) throw new TransportError("invalid_stream");
        buffer += decoder.decode(next.value, { stream: true });
      }
      let position = 0;
      for (let index = 0; index < buffer.length; index++) {
        const character = buffer[index];
        if (character !== "\r" && character !== "\n") continue;
        if (character === "\r" && index === buffer.length - 1 && !ended) break;
        const event = line(buffer.slice(position, index));
        if (character === "\r" && buffer[index + 1] === "\n") index++;
        position = index + 1;
        if (event) yield event;
      }
      buffer = buffer.slice(position);
      if (buffer.length > 65536) throw new TransportError("invalid_stream");
      if (ended) {
        // A truncated event has no dispatch boundary. Reconnect from the last complete id.
        break;
      }
    }
  } catch (error) {
    if (!signal?.aborted) throw error instanceof TransportError ? error : new TransportError("invalid_stream");
  } finally {
    signal?.removeEventListener("abort", abort);
    await reader.cancel().catch(() => undefined);
    reader.releaseLock();
  }
}

export function retryDelay(attempt: number, retryAfter: number | null = null, random: () => number = Math.random): number {
  const exponential = Math.min(30000, 500 * 2 ** Math.min(Math.max(attempt, 0), 6));
  const jitter = exponential * (0.75 + Math.max(0, Math.min(1, random())) * 0.5);
  return Math.min(120000, Math.max(jitter, retryAfter === null ? 0 : Math.max(0, retryAfter)));
}
function retryHint(response: Response): number | null {
  const value = response.headers.get("Retry-After");
  if (!value) return null;
  const delay = /^[0-9]+$/.test(value) ? Number(value) * 1000 : Date.parse(value) - Date.now();
  return Number.isFinite(delay) ? Math.max(0, Math.min(120000, delay)) : null;
}
async function boundedJSON(response: Response): Promise<Record<string, unknown>> {
  if (!response.headers.get("Content-Type")?.toLowerCase().includes("application/json") || !response.body) throw new TransportError("invalid_response");
  const reader = response.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let size = 0, contents = "";
  try {
    while (true) {
      const chunk = await reader.read();
      if (chunk.done) break;
      size += chunk.value.byteLength;
      if (size > 524288) throw new TransportError("invalid_response");
      contents += decoder.decode(chunk.value, { stream: true });
    }
    contents += decoder.decode();
    const value: unknown = JSON.parse(contents);
    if (!record(value)) throw new TransportError("invalid_response");
    return value;
  } catch { throw new TransportError("invalid_response"); }
  finally { await reader.cancel().catch(() => undefined); reader.releaseLock(); }
}
const safeCodes = new Set(["unauthorized", "invalid_session", "insufficient_scope", "forbidden", "tenant_inactive", "origin_not_allowed", "not_found", "attempt_changed", "not_retryable", "stale_retry", "attempt_limit", "stale_attempt", "stale_conversation", "terminal_turn", "preview_changed", "session_expired", "session_closed", "expired_event_history", "invalid_request", "invalid_cursor", "rate_limited", "provider_unavailable", "unavailable", "internal_error", "invalid_message", "message_too_long", "message_required", "invalid_idempotency_key", "request_too_large"]);
export async function checkedResponse(response: Response): Promise<Response> {
  if (response.ok) return response;
  let code = "request_failed";
  try {
    const data = await boundedJSON(response);
    if (record(data.error) && typeof data.error.code === "string" && safeCodes.has(data.error.code)) code = data.error.code;
  } catch { /* Only fixed, public error codes reach the client. */ }
  throw new TransportError(code, response.status, retryHint(response));
}
export async function jsonResponse(response: Response): Promise<Record<string, unknown>> { return boundedJSON(await checkedResponse(response)); }
export function pathId(value: string): string {
  if (!/^[A-Za-z0-9_-]{1,256}$/.test(value)) throw new TransportError("invalid_request");
  return encodeURIComponent(value);
}
export function apiBase(value: string, owner = false): URL {
  const url = new URL(value, window.location.href);
  if (!(["http:", "https:"].includes(url.protocol)) || url.username || url.password || url.search || url.hash || !url.pathname.endsWith("/conversations") || (owner && url.origin !== window.location.origin)) throw new TransportError("invalid_configuration");
  return url;
}
export async function request(url: string | URL, options: RequestInit, signal: AbortSignal): Promise<Response> {
  // The deadline covers body consumption too. Native healthy SSE leases end <30s.
  return fetch(url, { ...options, redirect: "error", cache: "no-store", signal: AbortSignal.any([signal, AbortSignal.timeout(45000)]) });
}
