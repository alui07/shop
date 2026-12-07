import { QueryClient } from '@tanstack/react-query';
import { afterEach, assert, describe, expect, it, vi } from 'vitest';
import { toSubmitErrors } from '@/lib/adminForms';
import { adminProduct } from '@/test/fixtures';
import { jsonResponse, stubFetch } from '@/test/fetchStub';
import { apiClient } from './client';
import { createApiMiddleware } from './middleware';
import {
  AdminProblemError,
  adminProductQuery,
  createProduct,
  refreshAfterSave,
  setStock,
  toAdminProblemError,
  updateProduct,
} from './admin';

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

const body = {
  name: 'n',
  description: 'd',
  priceMinor: 1,
  categorySlug: 'c',
  active: true,
  version: 0,
};

describe('writes', () => {
  it('send the CSRF header on POST and PUT', async () => {
    vi.spyOn(document, 'cookie', 'get').mockReturnValue('__Host-XSRF-TOKEN=tok');
    const middleware = createApiMiddleware(new QueryClient());
    apiClient.use(middleware);
    const fetchMock = stubFetch({
      '/api/admin/products': () => jsonResponse(adminProduct(7, 'Oak chair'), 201),
      '/api/admin/products/7': () => jsonResponse(adminProduct(7, 'Oak chair')),
      '/api/admin/products/7/stock': () => jsonResponse(adminProduct(7, 'Oak chair')),
    });

    await createProduct({ ...body, slug: 's' });
    await updateProduct(7, body);
    await setStock(7, { onHand: 1, version: 0 });
    apiClient.eject(middleware);

    expect(fetchMock.mock.calls.map(([request]) => request.method)).toEqual(['POST', 'PUT', 'PUT']);
    expect(fetchMock.mock.calls.map(([request]) => request.headers.get('X-XSRF-TOKEN'))).toEqual([
      'tok',
      'tok',
      'tok',
    ]);
  });

  it('throw the parsed problem when the API rejects them', async () => {
    stubFetch({
      '/api/admin/products/7': () =>
        jsonResponse(
          { type: 'tag:shop.dev,2026:validation', errors: [{ field: 'name', message: 'blank' }] },
          400,
        ),
    });

    const failure = await updateProduct(7, body).catch((error: unknown) => error);

    expect(failure).toBeInstanceOf(AdminProblemError);
    expect(failure).toMatchObject({
      status: 400,
      problem: { errors: [{ field: 'name', message: 'blank' }] },
    });
  });

  it('carry Retry-After of a 429 into the form message', async () => {
    stubFetch({
      '/api/admin/products/7': () =>
        new Response(JSON.stringify({ type: 'tag:shop.dev,2026:rate-limited', errors: [] }), {
          status: 429,
          headers: { 'Content-Type': 'application/problem+json', 'Retry-After': '7' },
        }),
    });

    const failure = await updateProduct(7, body).catch((error: unknown) => error);
    assert(failure instanceof AdminProblemError);

    expect(failure.retryAfterSeconds).toBe(7);
    expect(toSubmitErrors(failure, {}).form).toBe('Too many attempts. Try again in 7 seconds.');
  });

  it('throw an empty problem for an unreadable body', async () => {
    stubFetch({ '/api/admin/products/7': () => new Response('<html>', { status: 502 }) });

    const failure = await updateProduct(7, body).catch((error: unknown) => error);
    assert(failure instanceof AdminProblemError);

    expect([failure.status, failure.problem]).toEqual([502, { errors: [] }]);
  });

  it('throw status 0 when the request gets no answer', async () => {
    vi.stubGlobal('fetch', () => Promise.reject(new TypeError('offline')));

    const failure = await updateProduct(7, body).catch((error: unknown) => error);
    assert(failure instanceof AdminProblemError);

    expect([failure.status, failure.problem]).toEqual([0, { errors: [] }]);
  });
});

describe('refreshAfterSave', () => {
  it('stores the product and invalidates admin, catalog and product queries', () => {
    const queryClient = new QueryClient();
    const invalidate = vi.spyOn(queryClient, 'invalidateQueries');
    const product = adminProduct(7, 'Oak chair');

    refreshAfterSave(queryClient, product);

    expect(queryClient.getQueryData(adminProductQuery(7).queryKey)).toEqual(product);
    expect(invalidate.mock.calls.map(([filters]) => filters?.queryKey)).toEqual([
      ['admin'],
      ['products'],
      ['product', 'oak-chair'],
    ]);
  });
});

describe('toAdminProblemError', () => {
  it('keeps an AdminProblemError', () => {
    const failure = new AdminProblemError(409, { errors: [] });

    expect(toAdminProblemError(failure)).toBe(failure);
  });

  it('treats anything else as a request that got no answer', () => {
    expect(toAdminProblemError(new TypeError('boom'))).toMatchObject({
      status: 0,
      problem: { errors: [] },
    });
  });
});
