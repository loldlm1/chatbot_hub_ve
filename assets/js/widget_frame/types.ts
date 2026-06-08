export type PublicErrorCode =
  | "assistant_budget_exceeded"
  | "assistant_capacity_limited"
  | "assistant_rate_limited"
  | "assistant_unavailable"
  | "invalid_message"
  | "message_required"
  | "message_too_long"
  | "not_found"
  | "rate_limited"
  | "session_closed"
  | "session_expired"
  | "session_snapshot_rate_limited"
  | "turn_not_retryable";

export interface PublicRetryPayload {
  after_ms?: number | string | null;
}

export interface PublicErrorPayload {
  code?: PublicErrorCode | string | null;
  message?: string | null;
  retry_after_ms?: number | string | null;
  retry?: PublicRetryPayload | null;
  turn?: WidgetTurnPayload | null;
}

export interface PublicErrorEnvelope {
  error?: PublicErrorPayload | null;
  turn?: WidgetTurnPayload | null;
}

export interface WidgetTurnPayload {
  id?: string | null;
  status?: string | null;
  public_status?: string | null;
  tool_activity_text?: string | null;
  workflow_progress?: WidgetWorkflowProgress | null;
  retry_count?: number | null;
  user_sequence?: number | null;
  assistant_sequence?: number | null;
  inserted_at?: string | null;
  completed_at?: string | null;
  error?: PublicErrorPayload | null;
}

export interface WidgetPublicError extends Error {
  code: string;
  retryAfterMs: number | null;
  turn: WidgetTurnPayload | null;
}

export interface WidgetRetryState {
  retryable: boolean;
  retryAvailableAt: number | null;
}

export interface WidgetWorkflowProgress {
  phase_id?: string | null;
  phaseId?: string | null;
  label?: string | null;
  state?: string | null;
}

export interface WidgetMessage {
  role: "user" | "assistant" | string;
  content?: string;
  citations?: unknown[];
  presentation?: unknown;
  inserted_at?: string | null;
  timestamp?: string | null;
  streaming?: boolean;
  pendingLabel?: string;
  workflowTrail?: WidgetWorkflowProgress[];
  retryable?: boolean;
  retryAvailableAt?: number | null;
  turnId?: string | null;
}
