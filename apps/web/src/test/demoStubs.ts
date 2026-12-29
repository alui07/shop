import type { components } from '@/api/schema';
import { categories, demoVisitorMe, oakChair, oakChairDetail, productPage } from './fixtures';
import { jsonResponse, stubFetch } from './fetchStub';
import type { Responder } from './fetchStub';

export const DEMO_PATH = '/api/demo/session';

export function refusal(status: number, type?: string, retryAfter?: string): Response {
  return new Response(
    JSON.stringify({ type: type === undefined ? undefined : `tag:shop.dev,2026:${type}` }),
    { status, headers: retryAfter === undefined ? {} : { 'Retry-After': retryAfter } },
  );
}

/** A shop whose `/api/me` answers with `server.me`, which a test changes as the server would. */
export function stubDemoShop(
  responders: Record<string, Responder> = {},
  me: components['schemas']['Me'] = demoVisitorMe,
) {
  const server = { me };
  const fetchMock = stubFetch({
    '/api/me': () => jsonResponse(server.me),
    '/api/categories': () => jsonResponse(categories),
    '/api/products': () => jsonResponse(productPage([oakChair])),
    '/api/products/oak-chair': () => jsonResponse(oakChairDetail),
    '/api/cart': () =>
      jsonResponse({
        version: 0,
        lines: [],
        itemCount: 0,
        total: { amountMinor: 0, currency: 'EUR' },
      }),
    ...responders,
  });
  return { server, fetchMock };
}
