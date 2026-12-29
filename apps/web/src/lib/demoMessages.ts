import type { ProblemError } from '@/api/problemError';
import { failureMessage } from './failureMessage';

const MINUTE_MS = 60_000;
const REFUSALS = new Map([
  ['tag:shop.dev,2026:demo-busy', 'All demos are in use.'],
  ['tag:shop.dev,2026:demo-limit', 'You have started several demos from this connection.'],
]);

function minutes(count: number): string {
  return `${count} ${count === 1 ? 'minute' : 'minutes'}`;
}

export function demoStartFailureMessage(error: ProblemError): string {
  const refusal = REFUSALS.get(error.problem.type ?? '');
  if (refusal === undefined) {
    return failureMessage(error, 'The demo could not be started. Try again.');
  }
  const { retryAfterSeconds } = error;
  const wait =
    retryAfterSeconds === undefined
      ? 'later'
      : `in about ${minutes(Math.ceil(retryAfterSeconds / 60))}`;
  return `${refusal} Try again ${wait}.`;
}

export function demoTimeLeft(remainingMs: number): string {
  const left = remainingMs > 0 ? minutes(Math.ceil(remainingMs / MINUTE_MS)) : 'less than a minute';
  return `Demo: ${left} left`;
}
