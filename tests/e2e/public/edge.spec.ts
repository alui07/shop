import { expect, test } from '@playwright/test';
import { connect } from 'node:net';
import { publicHost, publicNode } from './env';
import { escapedSlashPath, traversalPaths, unroutedPaths } from './paths';
import { send } from './raw';
import type { RawRequest, RawResponse } from './raw';
import assert from 'node:assert';

// The public listener as an internet client meets it, without a browser.

const hsts = 'max-age=31536000';

type Extra = Partial<Pick<RawRequest, 'method' | 'headers' | 'body'>>;

function overHttps(path: string, extra: Extra = {}): Promise<RawResponse> {
  return send({ secure: true, address: publicNode, port: 443, host: publicHost, path, ...extra });
}

function connectionTo(port: number): Promise<string> {
  return new Promise((resolve) => {
    const socket = connect({ host: publicNode, port, timeout: 5000 });
    const finish = (outcome: string) => {
      socket.destroy();
      resolve(outcome);
    };
    socket.on('connect', () => finish('connected'));
    socket.on('timeout', () => finish('timeout'));
    socket.on('error', (error: NodeJS.ErrnoException) => finish(error.code ?? error.message));
  });
}

test('the public API answers, so the 404s below are not a dead site', async () => {
  for (const path of ['/api/status', '/api/categories', '/api/products', '/']) {
    expect((await overHttps(path)).status, path).toBe(200);
  }
});

for (const path of ['/', '/api/status?x=1']) {
  test(`plain HTTP redirects ${path} to HTTPS`, async () => {
    const response = await send({
      secure: false,
      address: publicNode,
      port: 80,
      host: publicHost,
      path,
    });
    expect([301, 302, 307, 308]).toContain(response.status);
    const { location } = response.headers;
    assert.ok(location, 'Location header');
    expect(new URL(location).href).toBe(`https://${publicHost}${path}`);
  });
}

// One path per route rule with a backend; the status does not matter, the header does.
for (const path of [
  '/',
  '/favicon.svg',
  '/api/categories',
  '/api/products',
  '/api/status',
  '/api/me',
  '/api/cart',
  '/api/checkout',
  '/api/orders',
  '/api/fake-psp/unknown',
  '/api/demo/session',
  '/logout',
]) {
  test(`${path} carries HSTS`, async () => {
    const response = await overHttps(path);
    expect(response.headers['strict-transport-security']).toBe(hsts);
  });
}

for (const path of unroutedPaths) {
  test(`${path} is not found on the public listener`, async () => {
    expect((await overHttps(path)).status).toBe(404);
  });
}

test('the payment webhook is not found for a POST either', async () => {
  const response = await overHttps('/api/payments/webhook', { method: 'POST', body: '{}' });
  expect(response.status).toBe(404);
});

for (const path of traversalPaths) {
  test(`${path} does not reach the admin API`, async () => {
    let response = await overHttps(path);
    // Envoy Gateway answers an escaped slash with a redirect to the unescaped path (its default,
    // UnescapeAndRedirect), so the path that redirect names is what must not be served.
    if (path === escapedSlashPath && response.status === 307) {
      const { location } = response.headers;
      assert.ok(location, 'Location header');
      const target = new URL(location, `https://${publicHost}`);
      expect(target.hostname).toBe(publicHost);
      response = await overHttps(target.pathname);
    }
    expect([400, 404]).toContain(response.status);
  });
}

test('the identity provider port is closed on the node', async () => {
  expect(await connectionTo(443)).toBe('connected');
  // Refused with no firewall; unreachable once host-firewall.sh rejects it as host-prohibited.
  expect(['ECONNREFUSED', 'EHOSTUNREACH', 'timeout']).toContain(await connectionTo(8089));
});

test('an oversized body is answered with 413 at the edge', async () => {
  const path = '/api/cart/lines/oak-desk';
  const headers = { 'Content-Type': 'application/json' };
  const small = await overHttps(path, { method: 'PUT', headers, body: '{"quantity":1}' });
  expect(small.status).not.toBe(413);

  const body = JSON.stringify({ quantity: 1, padding: 'x'.repeat(70 * 1024) });
  const large = await overHttps(path, { method: 'PUT', headers, body });
  expect(large.status).toBe(413);
  expect(large.body).toContain('tag:shop.dev,2026:body-too-large');
});

// Exhausts this address's checkout allowance for a minute; the order in private.spec.ts goes through shop-admin,
// which has no such limit.
test('a flood of checkout requests from one address is answered with 429 at the edge', async () => {
  let limited: RawResponse | undefined;
  for (let attempt = 0; attempt < 80 && !limited; attempt += 1) {
    const response = await overHttps('/api/checkout', { method: 'POST', body: '{}' });
    if (response.status === 429) {
      limited = response;
    }
  }
  assert.ok(limited, 'no 429 within 80 checkout requests');
  expect(limited.headers['retry-after']).toBe('60');
  expect(limited.headers['content-type']).toContain('application/problem+json');
  expect(limited.body).toContain('tag:shop.dev,2026:rate-limited');
});
