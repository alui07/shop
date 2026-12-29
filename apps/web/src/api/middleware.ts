import type { QueryClient } from '@tanstack/react-query';
import type { Middleware } from 'openapi-fetch';
import { CSRF_HEADER_NAME, readCsrfToken } from '@/lib/csrf';
import { DEMO_ENDED_TYPE } from '@/lib/failureMessage';
import { meQuery } from './session';

const SAFE_METHODS = new Set(['GET', 'HEAD', 'OPTIONS', 'TRACE']);
const ME_PATH = '/api/me';
const ADMIN_PATH = '/api/admin';
const DEMO_START_PATH = '/api/demo/session';

/**
 * Whether a refused write was refused because a demo is over. The write that ends an expired session
 * gets 403 for its stale CSRF token, later ones 401, so both are checked against a fresh `/api/me`.
 */
async function demoHasEnded(queryClient: QueryClient): Promise<boolean> {
  const before = queryClient.getQueryData(meQuery.queryKey);
  const sawDemo = Boolean(before?.demoEndsAt);
  const signedOutOfDemoShop = before?.authenticated === false && before.demoAvailable;
  if (!sawDemo && !signedOutOfDemoShop) {
    return false;
  }
  try {
    // An answer already on its way may predate the end.
    await queryClient.cancelQueries({ queryKey: meQuery.queryKey });
    const me = await queryClient.fetchQuery({ ...meQuery, staleTime: 0 });
    return !me.authenticated;
  } catch {
    return false;
  }
}

function demoEndedResponse(status: number): Response {
  return new Response(JSON.stringify({ type: DEMO_ENDED_TYPE }), {
    status,
    headers: { 'Content-Type': 'application/problem+json' },
  });
}

export function createApiMiddleware(queryClient: QueryClient): Middleware {
  return {
    onRequest({ request }) {
      const token = readCsrfToken();
      if (!SAFE_METHODS.has(request.method) && token !== undefined) {
        request.headers.set(CSRF_HEADER_NAME, token);
      }
      return request;
    },
    async onResponse({ request, response }) {
      const { pathname } = new URL(request.url);
      const refusedShopWrite =
        !SAFE_METHODS.has(request.method) &&
        (response.status === 401 || response.status === 403) &&
        !pathname.startsWith(ADMIN_PATH) &&
        pathname !== DEMO_START_PATH;
      if (refusedShopWrite && (await demoHasEnded(queryClient))) {
        return demoEndedResponse(response.status);
      }
      // A 401 from /api/me would refetch /api/me forever; any other 401 means the session ended.
      if (response.status === 401 && pathname !== ME_PATH) {
        void queryClient.invalidateQueries({ queryKey: meQuery.queryKey });
      }
      return response;
    },
  };
}
