import type { ProblemError } from '@/api/problemError';

export const IN_PROGRESS_TYPE = 'tag:shop.dev,2026:idempotency-in-progress';

/** Set by the API middleware on a write refused because the demo had ended. */
export const DEMO_ENDED_TYPE = 'tag:shop.web:demo-ended';

const STATUS_MESSAGES = new Map([
  [0, 'The request could not be sent. Check your connection and try again.'],
  [401, 'Your session has ended. Sign in again.'],
  [403, 'You do not have permission to do this.'],
  [503, 'The shop is temporarily unavailable. Try again in a moment.'],
]);

/** The fixed text for a status every write shares; undefined when the caller must explain it. */
export function statusMessage(status: number): string | undefined {
  return STATUS_MESSAGES.get(status);
}

export function tooManyAttemptsMessage(retryAfterSeconds?: number): string {
  let wait = 'a moment';
  if (retryAfterSeconds !== undefined) {
    wait = `${retryAfterSeconds} ${retryAfterSeconds === 1 ? 'second' : 'seconds'}`;
  }
  return `Too many attempts. Try again in ${wait}.`;
}

/** Text for a rejected write; the API's 503 details are fixed server texts, so they are safe to show. */
export function failureMessage(error: ProblemError, fallback: string): string {
  if (error.problem.type === IN_PROGRESS_TYPE) {
    return 'Your order is still being processed. Try again in a moment.';
  }
  if (error.problem.type === DEMO_ENDED_TYPE) {
    return 'Your demo has ended. Start a new demo to continue.';
  }
  if (error.status === 429) {
    return tooManyAttemptsMessage(error.retryAfterSeconds);
  }
  const serverText = error.status === 503 ? error.problem.detail : undefined;
  return serverText ?? statusMessage(error.status) ?? fallback;
}
