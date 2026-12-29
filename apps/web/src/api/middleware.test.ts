import { QueryClient } from '@tanstack/react-query';
import { createQuerySerializer, defaultBodySerializer, defaultPathSerializer } from 'openapi-fetch';
import type { MiddlewareCallbackParams } from 'openapi-fetch';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { anonymousMe, demoVisitorMe } from '@/test/fixtures';
import { createApiMiddleware } from './middleware';
import type { components } from './schema';

type Me = components['schemas']['Me'];

function callbackParams(request: Request): MiddlewareCallbackParams {
  return {
    request,
    schemaPath: new URL(request.url).pathname,
    params: {},
    id: 'test',
    options: {
      baseUrl: 'http://localhost',
      parseAs: 'json',
      querySerializer: createQuerySerializer(),
      bodySerializer: defaultBodySerializer,
      pathSerializer: defaultPathSerializer,
      fetch: globalThis.fetch,
    },
  };
}

afterEach(() => {
  vi.restoreAllMocks();
});

function setCookies(value: string) {
  vi.spyOn(document, 'cookie', 'get').mockReturnValue(value);
}

async function sendRequest(method: string) {
  const { onRequest } = createApiMiddleware(new QueryClient());
  const request = new Request('http://localhost/api/admin/products', { method });
  await onRequest?.(callbackParams(request));
  return request;
}

describe('CSRF header', () => {
  it('is added to unsafe requests', async () => {
    setCookies('__Host-XSRF-TOKEN=abc');

    expect((await sendRequest('POST')).headers.get('X-XSRF-TOKEN')).toBe('abc');
  });

  it('is not added to safe requests', async () => {
    setCookies('__Host-XSRF-TOKEN=abc');

    expect((await sendRequest('GET')).headers.get('X-XSRF-TOKEN')).toBeNull();
  });

  it('is not added when there is no token', async () => {
    setCookies('');

    expect((await sendRequest('DELETE')).headers.get('X-XSRF-TOKEN')).toBeNull();
  });
});

async function respond(path: string, status: number) {
  const queryClient = new QueryClient();
  const invalidate = vi.spyOn(queryClient, 'invalidateQueries').mockResolvedValue();
  const { onResponse } = createApiMiddleware(queryClient);
  const request = new Request(`http://localhost${path}`);
  await onResponse?.({ ...callbackParams(request), response: new Response(null, { status }) });
  return invalidate;
}

describe('401 handling', () => {
  it('invalidates the session query', async () => {
    const invalidate = await respond('/api/admin/products', 401);

    expect(invalidate).toHaveBeenCalledWith({ queryKey: ['me'] });
  });

  it('leaves the session query alone for other statuses', async () => {
    expect(await respond('/api/admin/products', 403)).not.toHaveBeenCalled();
  });

  it('does not refetch the session query after its own 401', async () => {
    expect(await respond('/api/me', 401)).not.toHaveBeenCalled();
  });
});

async function refuseWrite(path: string, me: Me | undefined, fetchedMe: () => Me) {
  const queryClient = new QueryClient();
  if (me !== undefined) {
    queryClient.setQueryData(['me'], me);
  }
  const fetched = vi.spyOn(queryClient, 'fetchQuery').mockImplementation(async () => fetchedMe());
  const { onResponse } = createApiMiddleware(queryClient);
  const request = new Request(`http://localhost${path}`, { method: 'POST' });
  const response = await onResponse?.({
    ...callbackParams(request),
    response: new Response(null, { status: 403 }),
  });
  return { fetched, response };
}

describe('a refused write on a demo shop', () => {
  const signedOut = demoVisitorMe;

  it('is marked when the session was already known to be gone', async () => {
    const { response } = await refuseWrite('/api/checkout', signedOut, () => signedOut);

    expect(response?.status).toBe(403);
    expect(await response?.json()).toEqual({ type: 'tag:shop.web:demo-ended' });
  });

  it('is left alone when the session cannot be read', async () => {
    const { response } = await refuseWrite('/api/checkout', signedOut, () => {
      throw new Error('offline');
    });

    expect(response?.body).toBeNull();
  });

  it.each([
    ['an admin write', '/api/admin/products', signedOut],
    ['the demo start', '/api/demo/session', signedOut],
    ['a shop without demos', '/api/checkout', anonymousMe],
    ['an unknown session', '/api/checkout', undefined],
  ])('is not looked into for %s', async (_case, path, me) => {
    const { fetched, response } = await refuseWrite(path, me, () => signedOut);

    expect(fetched).not.toHaveBeenCalled();
    expect(response?.body).toBeNull();
  });
});
