import { act, cleanup, fireEvent, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { ORDER_ID, orderOf } from '@/test/fixtures';
import { comesBefore } from '@/test/documentOrder';
import { jsonResponse, problemResponse, urlsRequested } from '@/test/fetchStub';
import type { Responder } from '@/test/fetchStub';
import { orderPath, pspPath, pspPayment, stubShop } from '@/test/paymentStubs';
import { RETURNED_FROM_PAYMENT } from '@/lib/paymentState';
import { renderApp } from '@/test/renderApp';
import { STATUS_LABELS } from '@/lib/orderStatus';

const noop = () => {};

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('order statuses and payment notes', () => {
  it.each([
    ['PAID', 'Paid'],
    ['REFUND_PENDING', 'Refund pending'],
    ['REFUNDED', 'Refunded'],
  ] as const)('shows a %s order without actions', async (status, label) => {
    stubShop({ [orderPath]: () => jsonResponse(orderOf({ status, paymentStatus: 'SUCCEEDED' })) });
    renderApp(`/orders/${ORDER_ID}`);

    expect(await screen.findByText(label)).toBeTruthy();
    expect(screen.getByText('Payment: Received')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Pay now' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Cancel order' })).toBeNull();
  });

  it('notes a late payment', async () => {
    stubShop({
      [orderPath]: () =>
        jsonResponse(orderOf({ status: 'PAID', paymentStatus: 'SUCCEEDED', latePayment: true })),
    });
    renderApp(`/orders/${ORDER_ID}`);

    expect(await screen.findByText('Paid after the reservation ended')).toBeTruthy();
  });

  it('shows no payment note for an order without a payment', async () => {
    stubShop({ [orderPath]: () => jsonResponse(orderOf()) });
    renderApp(`/orders/${ORDER_ID}`);

    await screen.findByText('Awaiting payment');
    expect(screen.queryByText(/^Payment:/)).toBeNull();
    expect(screen.queryByText('Paid after the reservation ended')).toBeNull();
  });
});

describe('Pay now', () => {
  it('is hidden once the reservation has ended', async () => {
    stubShop({ [orderPath]: () => jsonResponse(orderOf({ expiresAt: '2020-01-01T00:00:00Z' })) });
    renderApp(`/orders/${ORDER_ID}`);

    await screen.findByText('Expired');
    expect(screen.queryByRole('button', { name: 'Pay now' })).toBeNull();
  });

  it('starts the payment and opens the provider page', async () => {
    const fetchMock = stubShop({
      [orderPath]: () => jsonResponse(orderOf()),
      [`${orderPath}/payment`]: () => jsonResponse({ redirectUrl: '/fake-psp/tok_1' }),
      [pspPath]: () => jsonResponse(pspPayment),
    });
    const router = renderApp(`/orders/${ORDER_ID}`);

    fireEvent.click(await screen.findByRole('button', { name: 'Pay now' }));

    await waitFor(() => expect(router.state.location.pathname).toBe('/fake-psp/tok_1'));
    expect(urlsRequested(fetchMock, `${orderPath}/payment`)).toHaveLength(1);
  });

  it('ignores a second click while the payment starts', async () => {
    let release: (response: Response) => void = noop;
    const fetchMock = stubShop({
      [orderPath]: () => jsonResponse(orderOf()),
      [`${orderPath}/payment`]: () =>
        new Promise<Response>((resolve) => {
          release = resolve;
        }),
    });
    renderApp(`/orders/${ORDER_ID}`);

    const button = await screen.findByRole('button', { name: 'Pay now' });
    fireEvent.click(button);
    await waitFor(() => expect(button.getAttribute('aria-disabled')).toBe('true'));
    fireEvent.click(button);
    release(problemResponse(500));

    await screen.findByRole('alert');
    expect(urlsRequested(fetchMock, `${orderPath}/payment`)).toHaveLength(1);
  });

  it.each([
    [409, 'This order can no longer be paid.'],
    [500, 'The payment could not be started. Try again.'],
  ])('explains a %d', async (status, message) => {
    stubShop({
      [orderPath]: () => jsonResponse(orderOf()),
      [`${orderPath}/payment`]: () => problemResponse(status),
    });
    renderApp(`/orders/${ORDER_ID}`);

    const payNow = await screen.findByRole('button', { name: 'Pay now' });
    fireEvent.click(payNow);

    const alert = await screen.findByRole('alert');
    expect(alert.textContent).toBe(message);
    expect(comesBefore(alert, payNow)).toBe(true);
  });

  it.each([
    'https://evil.example/fake-psp/tok_1',
    '//evil.example/fake-psp/tok_1',
    'javascript:alert(1)',
  ])('refuses the redirect %s', async (redirectUrl) => {
    stubShop({
      [orderPath]: () => jsonResponse(orderOf()),
      [`${orderPath}/payment`]: () => jsonResponse({ redirectUrl }),
    });
    const router = renderApp(`/orders/${ORDER_ID}`);

    fireEvent.click(await screen.findByRole('button', { name: 'Pay now' }));

    expect((await screen.findByRole('alert')).textContent).toBe(
      'The payment could not be started. Try again.',
    );
    expect(router.state.location.pathname).toBe(`/orders/${ORDER_ID}`);
  });
});

function renderReturning(responders: Record<string, Responder>) {
  const fetchMock = stubShop(responders);
  const router = renderApp('/');
  return { fetchMock, router };
}

async function arrive(router: ReturnType<typeof renderApp>) {
  await router.navigate({
    to: '/orders/$id',
    params: { id: ORDER_ID },
    state: RETURNED_FROM_PAYMENT,
  });
}

describe('waiting for the payment confirmation', () => {
  it.each(['PENDING_PAYMENT', 'EXPIRED'] as const)(
    'polls a %s order and shows the paid order with its late note',
    async (status) => {
      vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] });
      let calls = 0;
      const { router } = renderReturning({
        [orderPath]: () =>
          jsonResponse(
            ++calls < 3
              ? orderOf({ status })
              : orderOf({ status: 'PAID', paymentStatus: 'SUCCEEDED', latePayment: true }),
          ),
      });
      await act(() => arrive(router));
      await vi.waitFor(() => expect(screen.getByText('Payment is being confirmed.')).toBeTruthy());
      for (const label of Object.values(STATUS_LABELS)) {
        expect(screen.queryByText(label)).toBeNull();
      }
      expect(screen.queryByText(/^Reserved until/)).toBeNull();
      expect(screen.queryByRole('button', { name: 'Pay now' })).toBeNull();
      expect(screen.queryByRole('button', { name: 'Cancel order' })).toBeNull();

      await act(() => vi.advanceTimersByTimeAsync(2500));

      await vi.waitFor(() => expect(screen.getByText('Paid')).toBeTruthy());
      expect(screen.getByText('Paid after the reservation ended')).toBeTruthy();
      expect(screen.queryByText('Payment is being confirmed.')).toBeNull();
      expect(calls).toBe(3);
    },
  );

  it('does not poll or show the confirming message once the server reports the payment failed', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] });
    const { fetchMock, router } = renderReturning({
      [orderPath]: () => jsonResponse(orderOf({ paymentStatus: 'FAILED' })),
    });
    await act(() => arrive(router));
    await vi.waitFor(() => expect(screen.getByText('Awaiting payment')).toBeTruthy());

    await act(() => vi.advanceTimersByTimeAsync(5000));

    expect(screen.queryByText('Payment is being confirmed.')).toBeNull();
    expect(screen.getByText('Payment: Failed')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Pay now' })).toBeTruthy();
    expect(urlsRequested(fetchMock, orderPath)).toHaveLength(1);
  });

  it('does not poll an expired order without the router state', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] });
    const fetchMock = stubShop({ [orderPath]: () => jsonResponse(orderOf({ status: 'EXPIRED' })) });
    renderApp(`/orders/${ORDER_ID}`);
    await vi.waitFor(() => expect(screen.getByText('Expired')).toBeTruthy());

    await act(() => vi.advanceTimersByTimeAsync(5000));

    expect(screen.queryByText('Payment is being confirmed.')).toBeNull();
    expect(urlsRequested(fetchMock, orderPath)).toHaveLength(1);
  });

  it('falls back to the plain presentation after 20 seconds', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] });
    const { fetchMock, router } = renderReturning({
      [orderPath]: () => jsonResponse(orderOf({ status: 'EXPIRED' })),
    });
    await act(() => arrive(router));
    await vi.waitFor(() => expect(screen.getByText('Payment is being confirmed.')).toBeTruthy());

    await act(() => vi.advanceTimersByTimeAsync(20_500));

    expect(screen.queryByText('Payment is being confirmed.')).toBeNull();
    expect(screen.getByText('Expired')).toBeTruthy();
    const callsAtTimeout = urlsRequested(fetchMock, orderPath).length;
    expect(callsAtTimeout).toBeGreaterThan(10);
    await act(() => vi.advanceTimersByTimeAsync(5000));
    expect(urlsRequested(fetchMock, orderPath)).toHaveLength(callsAtTimeout);
  });

  it('stops polling once the order is paid', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] });
    const { fetchMock, router } = renderReturning({
      [orderPath]: () => jsonResponse(orderOf({ status: 'PAID', paymentStatus: 'SUCCEEDED' })),
    });
    await act(() => arrive(router));
    await vi.waitFor(() => expect(screen.getByText('Paid')).toBeTruthy());

    await act(() => vi.advanceTimersByTimeAsync(5000));

    expect(urlsRequested(fetchMock, orderPath)).toHaveLength(1);
    expect(screen.queryByText('Payment is being confirmed.')).toBeNull();
  });
});
