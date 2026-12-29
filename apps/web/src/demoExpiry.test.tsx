import { cleanup, fireEvent, screen, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { apiClient } from '@/api/client';
import { createApiMiddleware } from '@/api/middleware';
import { stubDemoShop } from '@/test/demoStubs';
import {
  cartLine,
  cartOf,
  customerMe,
  demoCustomerMe,
  demoVisitorMe,
  ORDER_ID,
  orderOf,
} from '@/test/fixtures';
import { jsonResponse, problemResponse, urlsRequested } from '@/test/fetchStub';
import { renderApp } from '@/test/renderApp';

const demoMe = demoCustomerMe('2999-01-01T10:00:00Z');
const ENDED = 'Your demo has ended. Start a new demo to continue.';
const paymentPath = `/api/orders/${ORDER_ID}/payment`;

let eject = () => {};

afterEach(() => {
  eject();
  cleanup();
  vi.unstubAllGlobals();
});

/** Pays for an order while the server answers the write with `status` and `/api/me` with `after`. */
async function refusedPayment(before: typeof demoMe, after: typeof demoMe, status: number) {
  const { server, fetchMock } = stubDemoShop(
    {
      [`/api/orders/${ORDER_ID}`]: () => jsonResponse(orderOf()),
      [paymentPath]: () => {
        server.me = after;
        return problemResponse(status);
      },
    },
    before,
  );
  const router = renderApp(`/orders/${ORDER_ID}`);
  const middleware = createApiMiddleware(router.options.context.queryClient);
  apiClient.use(middleware);
  eject = () => apiClient.eject(middleware);

  fireEvent.click(await screen.findByRole('button', { name: 'Pay now' }));
  const alert = await screen.findByRole('alert');
  return { alert, fetchMock };
}

describe('a write after the demo ended', () => {
  it.each([401, 403])('says so on a %d and shows the ended bar at once', async (status) => {
    const { alert } = await refusedPayment(demoMe, demoVisitorMe, status);

    expect(alert.textContent).toBe(ENDED);
    const bar = screen.getByRole('region', { name: 'Demo' });
    expect(within(bar).getByRole('status').textContent).toBe('Your demo has ended');
  });

  it('keeps the usual text while the demo is still running', async () => {
    const { alert } = await refusedPayment(demoMe, demoMe, 403);

    expect(alert.textContent).toBe('You do not have permission to do this.');
  });

  it('asks a real customer to sign in again', async () => {
    const realMe = { ...customerMe, demoAvailable: true };

    const { alert, fetchMock } = await refusedPayment(realMe, demoVisitorMe, 401);

    expect(alert.textContent).toBe('Your session has ended. Sign in again.');
    expect(urlsRequested(fetchMock, paymentPath)).toHaveLength(1);
  });

  it('keeps the cart page usable for starting again', async () => {
    const { server } = stubDemoShop(
      {
        '/api/cart': () =>
          server.me.authenticated
            ? jsonResponse(cartOf([cartLine('oak-chair', 'Oak chair')]))
            : problemResponse(401),
        '/api/cart/lines/oak-chair': () => {
          server.me = demoVisitorMe;
          return problemResponse(403);
        },
      },
      demoMe,
    );
    const router = renderApp('/cart');
    const middleware = createApiMiddleware(router.options.context.queryClient);
    apiClient.use(middleware);
    eject = () => apiClient.eject(middleware);

    fireEvent.click(await screen.findByRole('button', { name: 'Remove Oak chair' }));

    expect(await screen.findByRole('heading', { name: 'Start a demo' })).toBeTruthy();
    expect(screen.getByRole('region', { name: 'Demo' })).toBeTruthy();
  });
});
