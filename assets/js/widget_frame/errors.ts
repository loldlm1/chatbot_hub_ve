import type { PublicErrorEnvelope, PublicErrorPayload, WidgetPublicError } from "./types";

const DEFAULT_RETRY_AFTER_MS = 30_000;
const MAX_RETRY_AFTER_MS = 120_000;

const normalizeRetryAfterMs = (value: unknown): number | null => {
  const parsed =
    typeof value === "number"
      ? value
      : typeof value === "string"
        ? Number.parseInt(value, 10)
        : Number.NaN;

  if (!Number.isFinite(parsed) || parsed <= 0) {
    return null;
  }

  return Math.min(Math.max(Math.round(parsed), 1_000), MAX_RETRY_AFTER_MS);
};

export const retryAfterMsFromPayload = (payload: PublicErrorPayload): number | null =>
  normalizeRetryAfterMs(payload.retry_after_ms) ?? normalizeRetryAfterMs(payload.retry?.after_ms);

export const providerRetryAvailableAt = (error: Pick<WidgetPublicError, "code" | "retryAfterMs">): number | null => {
  if (error.code !== "assistant_rate_limited") {
    return null;
  }

  const retryAfterMs = error.retryAfterMs ?? DEFAULT_RETRY_AFTER_MS;
  return Date.now() + retryAfterMs;
};

export const publicError = (data: PublicErrorEnvelope | PublicErrorPayload | null): WidgetPublicError => {
  const envelope = data && "error" in data ? data : null;
  const source = (envelope?.error || data || {}) as PublicErrorPayload;
  const error = new Error(source.message || "Assistant unavailable") as WidgetPublicError;

  error.code = source.code || "assistant_unavailable";
  error.retryAfterMs = retryAfterMsFromPayload(source);
  error.turn = envelope?.turn || source.turn || null;

  return error;
};

export const isRecoverableSnapshotError = (error: Partial<WidgetPublicError> | null | undefined): boolean =>
  error?.code === "session_snapshot_rate_limited";

export const retryCountdownLabel = (availableAt: number, now = Date.now()): string => {
  const seconds = Math.max(1, Math.ceil((availableAt - now) / 1000));
  return `Reintentar en ${seconds}s`;
};

export const statusText = (error: Partial<WidgetPublicError>): string => {
  if (error.code === "session_snapshot_rate_limited") {
    return "Estamos actualizando la conversacion. Intenta de nuevo en unos segundos.";
  }
  if (error.code === "rate_limited") {
    return "Demasiados mensajes. Intenta de nuevo en un momento.";
  }
  if (error.code === "assistant_rate_limited") {
    return "El proveedor de IA esta ocupado. Podras reintentar en un momento.";
  }
  if (error.code === "message_too_long") return "Ese mensaje es muy largo.";
  if (error.code === "session_expired") return "La sesion expiro. Abre una nueva conversacion.";
  if (error.code === "assistant_budget_exceeded") return "El asistente alcanzo su limite temporal.";
  return "No pudimos responder ahora. Intenta nuevamente.";
};

export const fallbackText = (error: Partial<WidgetPublicError>): string => {
  if (error.code === "session_snapshot_rate_limited") {
    return "Estoy actualizando esta conversacion. Intenta de nuevo en unos segundos.";
  }
  if (error.code === "rate_limited") {
    return "Estoy recibiendo muchos mensajes desde esta pagina. Prueba otra vez en un momento.";
  }
  if (error.code === "assistant_rate_limited") {
    return "El proveedor de IA esta temporalmente ocupado. Puedes reintentar en un momento.";
  }
  return "No pude completar la respuesta ahora. Puedes intentar de nuevo con otra pregunta.";
};
