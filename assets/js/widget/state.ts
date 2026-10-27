import type { ChatEvent, Citation, WidgetState } from "./types.js";

export function initialState(): WidgetState {
  return { phase: "idle", conversation: null, turn: null, cursor: "0", boundGeneration: null, pending: null, messages: [], tool: "", problem: "", canRetry: false };
}
export function active(state: WidgetState): boolean {
  return ["creating", "submitting", "streaming", "reconnecting"].includes(state.phase);
}
export function liveTurn(state: WidgetState): boolean {
  return !!state.turn && ["queued", "running"].includes(state.turn.status);
}
export function compareCursor(left: string, right: string): number {
  return left.length === right.length ? (left === right ? 0 : left < right ? -1 : 1) : left.length < right.length ? -1 : 1;
}

/** Returns false for duplicates. Claim generation is bound once per attempt. */
export function applyEvent(state: WidgetState, event: ChatEvent): boolean {
  const turn = state.turn;
  if (!turn || event.turn_id !== turn.id || event.attempt !== turn.attempt || !Number.isSafeInteger(event.generation) || event.generation < turn.generation) throw new Error("Changed response");
  if (state.boundGeneration === null) state.boundGeneration = event.generation;
  if (event.generation !== state.boundGeneration) throw new Error("Changed response");
  if (compareCursor(event.id, state.cursor) <= 0) return false;
  const answer = state.messages[state.messages.length - 1];
  if (!answer || answer.role !== "assistant") throw new Error("Invalid response");
  switch (event.type) {
    case "turn.started": break;
    case "text.delta": {
      const text = event.payload.text;
      if (typeof text !== "string" || new TextEncoder().encode(text).length > 8000 || new TextEncoder().encode(answer.text + text).length > 262144) throw new Error("Invalid response");
      answer.text += text;
      break;
    }
    case "tool.started":
    case "tool.completed": {
      const name = event.payload.name;
      const status = event.payload.status;
      if (!(["search_products", "read_product_facts"].includes(String(name))) || !["started", "completed", "failed"].includes(String(status))) throw new Error("Invalid response");
      state.tool = status === "failed" ? "toolFailed" : status === "completed" ? "" : name === "search_products" ? "searching" : "reading";
      break;
    }
    case "turn.completed":
      if (!Number.isSafeInteger(event.payload.conversation_version) || !Array.isArray(event.payload.citations)) throw new Error("Invalid response");
      answer.citations = event.payload.citations.slice(0, 5).filter((value) => value && typeof value === "object" && !Array.isArray(value)) as Citation[];
      if (state.conversation) state.conversation.version = event.payload.conversation_version as number;
      state.phase = "completed"; turn.status = "completed"; state.tool = ""; state.pending = null; break;
    case "turn.failed":
      state.phase = "failed"; turn.status = "failed"; state.tool = ""; state.canRetry = true; state.pending = null; state.problem = "unavailable"; break;
    case "turn.cancelled":
      state.phase = "cancelled"; turn.status = "cancelled"; state.tool = ""; state.canRetry = true; state.pending = null; break;
    default: throw new Error("Invalid response");
  }
  state.cursor = event.id;
  return true;
}
