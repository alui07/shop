import type { Query, QueryClient } from '@tanstack/react-query';
import { ApiError } from './catalog';
import { apiClient } from './client';
import { ProblemError, sendRequest, toProblemError } from './problemError';
import { meQuery } from './session';

export const START_DEMO_KEY = ['start-demo'];

const CUSTOMER_QUERY_ROOTS = new Set<unknown>([
  'cart',
  'orders',
  'order',
  'order-email',
  'fake-psp-payment',
]);

function isCustomerQuery({ queryKey }: Query): boolean {
  return CUSTOMER_QUERY_ROOTS.has(queryKey[0]);
}

/** A new request for `/api/me` also issues the CSRF cookie that the start needs. */
async function isSignedIn(queryClient: QueryClient): Promise<boolean> {
  try {
    const me = await queryClient.fetchQuery({ ...meQuery, staleTime: 0 });
    return me.authenticated;
  } catch (error) {
    throw error instanceof ApiError
      ? new ProblemError(error.status, { errors: [] })
      : toProblemError(error);
  }
}

function postDemo() {
  return sendRequest(apiClient.POST('/api/demo/session'));
}

export async function startDemo(queryClient: QueryClient): Promise<void> {
  if (!(await isSignedIn(queryClient))) {
    try {
      await postDemo();
    } catch (error) {
      // A request that ends an expired session is refused once for its stale CSRF token.
      if (toProblemError(error).status !== 403) {
        throw error;
      }
      if (!(await isSignedIn(queryClient))) {
        await postDemo();
      }
    }
  }
  // Resetting clears what an earlier demo cached before the new session is shown.
  await Promise.all([
    queryClient.resetQueries({ predicate: isCustomerQuery }),
    queryClient.invalidateQueries({ queryKey: meQuery.queryKey }),
  ]);
}
