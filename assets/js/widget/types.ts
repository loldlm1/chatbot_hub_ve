export type Locale = "en" | "es";
export type Presentation = "floating" | "embedded";
export interface Placement { hidden?: boolean; bottom?: number; right?: number; top?: number }
export interface Conversation { id: string; status: string; expires_at: string; version: number }
export interface Turn { id: string; status: "queued" | "running" | "completed" | "failed" | "cancelled"; attempt: number; generation: number; error: string | null }
export interface Message { role: "user" | "assistant"; sequence: number; text: string }
export type Fact = string | number | boolean | null;
export interface Citation { [field: string]: Fact }
export type EventType = "turn.started" | "text.delta" | "tool.started" | "tool.completed" | "turn.completed" | "turn.failed" | "turn.cancelled";
export interface ChatEvent { id: string; type: EventType; turn_id: string; attempt: number; generation: number; payload: Record<string, unknown> }

/** Transports carry authority; appearance, locale and placement never do. */
export interface Transport {
  create(signal: AbortSignal): Promise<Conversation>;
  read(id: string, signal: AbortSignal): Promise<{ conversation: Conversation; messages: Message[] }>;
  submit(id: string, input: string, clientId: string, signal: AbortSignal): Promise<Turn>;
  events(id: string, turn: Turn, cursor: string, signal: AbortSignal): AsyncIterable<ChatEvent>;
  cancel(id: string, turn: Turn, signal: AbortSignal): Promise<Turn>;
  retry(id: string, turn: Turn, retryKey: string, signal: AbortSignal): Promise<Turn>;
  dispose(): void;
}
export interface MountOptions {
  transport: Transport;
  locale?: Locale;
  presentation?: Presentation;
  placement?: Placement;
  title?: string;
  requireStart?: boolean;
}
export interface WidgetHandle {
  open(): void;
  close(): void;
  startNewConversation(): Promise<void>;
  updatePlacement(placement: Placement): void;
  destroy(): void;
}
export type Phase = "idle" | "creating" | "ready" | "submitting" | "streaming" | "reconnecting" | "uncertain" | "completed" | "cancelled" | "failed" | "blocked";
export interface DisplayMessage { id: string; role: "user" | "assistant"; text: string; citations: Citation[] }
export interface WidgetState {
  phase: Phase;
  conversation: Conversation | null;
  turn: Turn | null;
  cursor: string;
  boundGeneration: number | null;
  pending: { input: string; clientId: string } | null;
  messages: DisplayMessage[];
  tool: "searching" | "reading" | "toolFailed" | "";
  problem: "" | "connection" | "uncertain" | "changed" | "expired" | "auth" | "unavailable" | "invalid" | "limit";
  canRetry: boolean;
}
