import { cleanup, fireEvent, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cartOf, customerMe, ORDER_ID, orderOf } from '@/test/fixtures';
import { jsonResponse, stubFetch, urlsRequested } from '@/test/fetchStub';
import { renderApp } from '@/test/renderApp';
import { Route as OrderRoute } from '@/routes/orders.$id';
import { Route as ProviderRoute } from '@/routes/fake-psp.$token';

const orderPath = `/api/orders/${ORDER_ID}`;
const pspPath = '/api/fake-psp/payments/tok_1';
const pspPayment = {
  amountMinor: 10_000,
  currency: 'EUR',
  expiresAt: '2999-01-01T10:20:00Z',
  merchantReference: '22222222-2222-4222-8222-222222222222',
  returnUrl: `/orders/${ORDER_ID}`,
  status: 'PENDING',
};

const restores: Array<() => void> = [];
const noop = () => {};

/** Keeps navigations to the route pending, as a slow chunk download does, until released. */
function holdNavigationTo(route: typeof OrderRoute | typeof ProviderRoute) {
  let release = noop;
  const held = new Promise<void>((resolve) => {
    release = resolve;
  });
  const { options } = route;
  const { loader } = options;
  const requested = vi.fn(() => held);
  options.loader = requested;
  restores.push(() => {
    release();
    options.loader = loader;
  });
  return { requested, release: () => release() };
}

function stubShop() {
  return stubFetch({
    '/api/me': () => jsonResponse(customerMe),
    '/api/cart': () => jsonResponse(cartOf([], 0)),
    '/api/categories': () => jsonResponse([]),
    [orderPath]: () => jsonResponse(orderOf()),
    [`${orderPath}/payment`]: () => jsonResponse({ redirectUrl: '/fake-psp/tok_1' }),
    [pspPath]: () => jsonResponse(pspPayment),
    [`${pspPath}/complete`]: () => jsonResponse({ ...pspPayment, status: 'SUCCEEDED' }),
  });
}

afterEach(() => {
  restores.splice(0).forEach((restore) => restore());
  cleanup();
  vi.unstubAllGlobals();
});

describe('shell while a payment navigation is pending', () => {
  it('keeps Pay now busy in the store shell until the provider page shows', async () => {
    const fetchMock = stubShop();
    const navigation = holdNavigationTo(ProviderRoute);
    renderApp(`/orders/${ORDER_ID}`);

    fireEvent.click(await screen.findByRole('button', { name: 'Pay now' }));
    await waitFor(() => expect(navigation.requested).toHaveBeenCalled());

    const button = screen.getByRole('button', { name: 'Pay now' });
    fireEvent.click(button);
    expect(button.getAttribute('aria-disabled')).toBe('true');
    expect(screen.getByRole('banner')).toBeTruthy();
    expect(urlsRequested(fetchMock, `${orderPath}/payment`)).toHaveLength(1);

    navigation.release();
    await screen.findByRole('heading', { name: 'Fake payment provider' });
    expect(screen.queryByRole('banner')).toBeNull();
  });

  it('keeps the provider page bare until the order page shows', async () => {
    stubShop();
    const navigation = holdNavigationTo(OrderRoute);
    renderApp('/fake-psp/tok_1');

    fireEvent.click(await screen.findByRole('button', { name: 'Pay' }));
    await waitFor(() => expect(navigation.requested).toHaveBeenCalled());

    expect(screen.getByRole('heading', { level: 1 }).textContent).toBe('Fake payment provider');
    expect(screen.queryByRole('banner')).toBeNull();
    expect(screen.queryByRole('contentinfo')).toBeNull();
    expect(document.title).toBe('Fake payment provider');
    expect(screen.getByRole('button', { name: 'Pay' }).getAttribute('aria-disabled')).toBe('true');

    navigation.release();
    await screen.findByRole('heading', { name: 'Order' });
    expect(screen.getByRole('banner')).toBeTruthy();
  });
});
