import type { WidgetRetryState } from "./types";

export const clearedRetryState = (): WidgetRetryState => ({
  retryable: false,
  retryAvailableAt: null
});

export const failedRetryState = (
  turnId: string | null | undefined,
  retryAvailableAt: number | null
): WidgetRetryState => ({
  retryable: Boolean(turnId),
  retryAvailableAt
});
