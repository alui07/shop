import { act, cleanup, fireEvent, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { anonymousMe, customerMe, ORDER_ID, orderOf } from '@/test/fixtures';
import { jsonResponse, problemResponse, urlsRequested } from '@/test/fetchStub';
import type { Responder } from '@/test/fetchStub';
import { pspPath, pspPayment, orderPath, stubShop } from '@/test/paymentStubs';
import { isReturnedFromPayment } from '@/lib/paymentState';
import { renderApp } from '@/test/renderApp';

const noop = () => {};

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function stubPayment(complete: Responder, payment: unknown = pspPayment) {
  return stubShop({
    [pspPath]: () => jsonResponse(payment),
    [`${pspPath}/complete`]: complete,
    [orderPath]: () => jsonResponse(orderOf({ status: 'PAID', paymentStatus: 'SUCCEEDED' })),
  });
}

const conflict = () =>
  new Response(
    JSON.stringify({ type: 'tag:shop.dev,2026:payment-state', status: 409, title: 'x' }),
    { status: 409, headers: { 'Content-Type': 'application/problem+json' } },
  );

function stubConflict(secondRead: Responder) {
  let reads = 0;
  stubShop({
    [pspPath]: (url, request) =>
      ++reads === 1 ? jsonResponse(pspPayment) : secondRead(url, request),
    [`${pspPath}/complete`]: conflict,
    [orderPath]: () => jsonResponse(orderOf({ status: 'PAID', paymentStatus: 'SUCCEEDED' })),
  });
}

describe('fake provider page', () => {
  it('shows the amount, reference, expiry and the test banner', async () => {
    stubPayment(() => jsonResponse(pspPayment));
    renderApp('/fake-psp/tok_1');

    expect((await screen.findByRole('heading', { level: 1 })).textContent).toBe(
      'Fake payment provider',
    );
    const notice = screen.getByText('Test page: no real payment is taken');
    const title = screen.getByRole('heading', { level: 1 });
    expect(notice.compareDocumentPosition(title) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(await screen.findByText('Amount €100.00')).toBeTruthy();
    expect(screen.getByText(`Merchant reference ${pspPayment.merchantReference}`)).toBeTruthy();
    expect(screen.getByText('Jan 1, 2999, 10:20:00 AM UTC')).toBeTruthy();
    expect(document.title).toBe('Fake payment provider');
  });

  it.each([
    ['Pay', 'SUCCEEDED'],
    ['Decline', 'DECLINED'],
  ])('%s completes with %s and returns to the order', async (name, outcome) => {
    const bodies: Array<unknown> = [];
    stubPayment(async (_url, request) => {
      bodies.push(await request.json());
      return jsonResponse({ ...pspPayment, status: outcome });
    });
    const router = renderApp('/fake-psp/tok_1');

    fireEvent.click(await screen.findByRole('button', { name }));

    await waitFor(() => expect(router.state.location.pathname).toBe(`/orders/${ORDER_ID}`));
    expect(bodies).toEqual([{ outcome }]);
    expect(isReturnedFromPayment(router.state.location.state)).toBe(outcome === 'SUCCEEDED');
  });

  it('shows the normal order view after a declined payment, without the confirming message', async () => {
    stubShop({
      [pspPath]: () => jsonResponse(pspPayment),
      [`${pspPath}/complete`]: () => jsonResponse({ ...pspPayment, status: 'DECLINED' }),
      [orderPath]: () => jsonResponse(orderOf({ paymentStatus: 'FAILED' })),
    });
    renderApp('/fake-psp/tok_1');

    fireEvent.click(await screen.findByRole('button', { name: 'Decline' }));

    expect(await screen.findByText('Awaiting payment')).toBeTruthy();
    expect(screen.queryByText('Payment is being confirmed.')).toBeNull();
    expect(screen.getByRole('button', { name: 'Pay now' })).toBeTruthy();
  });

  it('ignores a second click while completing', async () => {
    let release: (response: Response) => void = noop;
    const fetchMock = stubPayment(
      () =>
        new Promise<Response>((resolve) => {
          release = resolve;
        }),
    );
    renderApp('/fake-psp/tok_1');

    const pay = await screen.findByRole('button', { name: 'Pay' });
    fireEvent.click(pay);
    await waitFor(() => expect(pay.getAttribute('aria-disabled')).toBe('true'));
    fireEvent.click(pay);
    release(problemResponse(500));

    await screen.findByRole('alert');
    expect(urlsRequested(fetchMock, `${pspPath}/complete`)).toHaveLength(1);
  });

  it('says the payment has expired on a payment-state conflict and focuses the message', async () => {
    stubPayment(
      () =>
        new Response(
          JSON.stringify({ type: 'tag:shop.dev,2026:payment-state', status: 409, title: 'x' }),
          { status: 409, headers: { 'Content-Type': 'application/problem+json' } },
        ),
    );
    renderApp('/fake-psp/tok_1');

    fireEvent.click(await screen.findByRole('button', { name: 'Pay' }));

    const alert = await screen.findByRole('alert');
    expect(alert.textContent).toBe('This payment has expired');
    await waitFor(() => expect(document.activeElement).toBe(alert));
    expect(screen.getByRole('link', { name: 'Back to order' })).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Pay' })).toBeNull();
  });

  it('says the payment is already completed when the refreshed payment is no longer pending', async () => {
    stubConflict(() => jsonResponse({ ...pspPayment, status: 'SUCCEEDED' }));
    const router = renderApp('/fake-psp/tok_1');

    fireEvent.click(await screen.findByRole('button', { name: 'Pay' }));

    const message = await screen.findByText('This payment is already completed.');
    expect(screen.queryByText('This payment has expired')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Pay' })).toBeNull();
    await waitFor(() => expect(document.activeElement).toBe(message));
    fireEvent.click(screen.getByRole('link', { name: 'Back to order' }));
    await waitFor(() => expect(router.state.location.pathname).toBe(`/orders/${ORDER_ID}`));
  });

  it('still says expired when the refreshed payment cannot be read', async () => {
    stubConflict(() => problemResponse(500));
    renderApp('/fake-psp/tok_1');

    fireEvent.click(await screen.findByRole('button', { name: 'Pay' }));

    expect(await screen.findByText('This payment has expired')).toBeTruthy();
  });

  it('shows the expired panel instead of the buttons when the session has already ended', async () => {
    stubPayment(() => jsonResponse(pspPayment), {
      ...pspPayment,
      expiresAt: '2020-01-01T00:00:00Z',
    });
    renderApp('/fake-psp/tok_1');

    expect((await screen.findByRole('alert')).textContent).toBe('This payment has expired');
    expect(screen.queryByRole('button', { name: 'Pay' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Decline' })).toBeNull();
    expect(screen.getByRole('link', { name: 'Back to order' })).toBeTruthy();
  });

  it('replaces the buttons when the session ends while the page is open', async () => {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'Date'] });
    vi.setSystemTime(new Date('2026-11-19T10:00:00Z'));
    stubPayment(() => jsonResponse(pspPayment), {
      ...pspPayment,
      expiresAt: '2026-11-19T10:00:30Z',
    });
    renderApp('/fake-psp/tok_1');
    await vi.waitFor(() => expect(screen.getByRole('button', { name: 'Pay' })).toBeTruthy());

    await act(() => vi.advanceTimersByTimeAsync(31_000));

    expect(screen.queryByRole('button', { name: 'Pay' })).toBeNull();
    expect(screen.getByText('This payment has expired')).toBeTruthy();
  });

  it('shows a generic error for any other failure', async () => {
    stubPayment(() => problemResponse(500));
    renderApp('/fake-psp/tok_1');

    fireEvent.click(await screen.findByRole('button', { name: 'Decline' }));

    expect((await screen.findByRole('alert')).textContent).toBe(
      'The payment could not be completed. Try again.',
    );
  });

  it('does not follow a return address that is not an order of this site', async () => {
    stubPayment(() => jsonResponse({ ...pspPayment, returnUrl: 'https://evil.example/orders/x' }));
    const router = renderApp('/fake-psp/tok_1');

    fireEvent.click(await screen.findByRole('button', { name: 'Pay' }));

    expect((await screen.findByRole('alert')).textContent).toBe(
      'The payment could not be completed. Try again.',
    );
    expect(router.state.location.pathname).toBe('/fake-psp/tok_1');
  });

  it('offers no buttons for a payment that is already completed', async () => {
    stubPayment(() => jsonResponse(pspPayment), { ...pspPayment, status: 'SUCCEEDED' });
    renderApp('/fake-psp/tok_1');

    expect(await screen.findByText('This payment is already completed.')).toBeTruthy();
    expect(screen.queryByRole('button', { name: 'Pay' })).toBeNull();
    expect(screen.getByRole('link', { name: 'Back to order' }).getAttribute('href')).toBe(
      `/orders/${ORDER_ID}`,
    );
  });

  it('offers no way back when the return address is not an order of this site', async () => {
    stubPayment(() => jsonResponse(pspPayment), {
      ...pspPayment,
      status: 'DECLINED',
      returnUrl: 'https://evil.example/orders/x',
    });
    renderApp('/fake-psp/tok_1');

    await screen.findByText('This payment is already completed.');
    expect(screen.queryByRole('link', { name: 'Back to order' })).toBeNull();
  });

  it('shows not found for an unknown payment', async () => {
    stubShop({ [pspPath]: () => problemResponse(404) });
    renderApp('/fake-psp/tok_1');

    expect(await screen.findByRole('heading', { name: 'Payment not found' })).toBeTruthy();
  });

  it.each([
    [401, anonymousMe, 'You need to sign in to shop.'],
    [403, customerMe, 'This area is only for customers.'],
  ])('shows the gate for a %d', async (status, me, text) => {
    stubShop({ [pspPath]: () => problemResponse(status) }, me);
    renderApp('/fake-psp/tok_1');

    expect(await screen.findByText(text)).toBeTruthy();
  });

  it('shows an error and a loading message', async () => {
    stubShop({ [pspPath]: () => problemResponse(500) });
    renderApp('/fake-psp/tok_1');

    expect((await screen.findByRole('alert')).textContent).toBe('The payment could not be loaded.');
  });

  it('shows loading', async () => {
    stubShop({ [pspPath]: () => new Promise<Response>(() => {}) });
    renderApp('/fake-psp/tok_1');

    expect(await screen.findByText('Loading payment')).toBeTruthy();
  });
});
