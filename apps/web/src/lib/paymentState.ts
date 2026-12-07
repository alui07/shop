import type { HistoryState } from '@tanstack/react-router';

export const CONFIRMATION_POLL_MS = 1000;
export const CONFIRMATION_TIMEOUT_MS = 20_000;

/**
 * Router state set when the provider page sends the shopper back to the order. The router's HistoryState
 * cannot be augmented without a direct dependency on its history package, so the extra key rides on an intersection.
 */
export const RETURNED_FROM_PAYMENT: HistoryState & { fromPayment: true } = { fromPayment: true };

export function isReturnedFromPayment(state: HistoryState): boolean {
  return 'fromPayment' in state && state.fromPayment === true;
}
