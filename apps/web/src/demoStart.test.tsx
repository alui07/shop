import { cleanup, fireEvent, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { DEMO_PATH, refusal, stubDemoShop } from '@/test/demoStubs';
import { customerMe, demoCustomerMe, demoVisitorMe } from '@/test/fixtures';
import { jsonResponse, problemResponse, urlsRequested } from '@/test/fetchStub';
import { renderApp } from '@/test/renderApp';

const ENDS_AT = '2999-01-01T10:00:00Z';
const noop = () => {};

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

async function headerButton() {
  return within(await screen.findByRole('banner')).findByRole('button', { name: 'Try the demo' });
}

describe('offering the demo', () => {
  it('replaces Sign in for a signed-out visitor, with the portfolio note in the footer', async () => {
    stubDemoShop();
    renderApp('/');

    expect(await headerButton()).toBeTruthy();
    expect(screen.queryByRole('link', { name: 'Sign in' })).toBeNull();
    expect(screen.queryByRole('region', { name: 'Demo' })).toBeNull();
    expect(screen.getByRole('contentinfo').textContent).toContain(
      'Pell & Marsh is a portfolio demo. It takes no real orders or payments.',
    );
  });

  it('keeps Sign in on the admin area', async () => {
    stubDemoShop();
    renderApp('/admin');

    expect(await screen.findByRole('heading', { name: 'Sign in' })).toBeTruthy();
    expect(screen.getAllByRole('link', { name: 'Sign in' })).toHaveLength(2);
    expect(screen.queryByRole('button', { name: 'Try the demo' })).toBeNull();
  });

  it('is what a customer page asks a signed-out visitor to do', async () => {
    stubDemoShop({ '/api/cart': () => problemResponse(401) });
    renderApp('/cart');

    expect(await screen.findByRole('heading', { name: 'Start a demo' })).toBeTruthy();
    const main = screen.getByRole('main');
    expect(within(main).getByRole('button', { name: 'Try the demo' })).toBeTruthy();
    expect(within(main).queryByRole('link', { name: 'Sign in' })).toBeNull();
    expect(document.title).toBe('Start a demo | Pell & Marsh');
  });

  it('replaces Sign in to buy on a product', async () => {
    stubDemoShop();
    renderApp('/products/oak-chair');

    await screen.findByRole('heading', { name: 'Oak chair' });

    expect(
      await within(screen.getByRole('main')).findByRole('button', { name: 'Try the demo' }),
    ).toBeTruthy();
    expect(screen.queryByRole('link', { name: 'Sign in to buy' })).toBeNull();
  });
});

describe('starting a demo', () => {
  it('starts once while pending, then shows the focused demo bar', async () => {
    let release: (response: Response) => void = noop;
    const { server, fetchMock } = stubDemoShop({
      [DEMO_PATH]: () =>
        new Promise<Response>((resolve) => {
          release = resolve;
        }),
    });
    renderApp('/products/oak-chair');
    const button = await headerButton();
    button.focus();

    fireEvent.click(button);
    fireEvent.click(button);

    await waitFor(() => expect(button.getAttribute('aria-disabled')).toBe('true'));
    fireEvent.click(button);
    expect(document.activeElement).toBe(button);
    await waitFor(() => expect(urlsRequested(fetchMock, DEMO_PATH)).toHaveLength(1));

    server.me = demoCustomerMe(ENDS_AT);
    release(jsonResponse({ endsAt: ENDS_AT }, 201));

    const bar = await screen.findByRole('region', { name: 'Demo' });
    expect(bar.textContent).toMatch(/^Demo: \d+ minutes left$/);
    await waitFor(() => expect(document.activeElement).toBe(bar));
    expect(screen.queryByRole('button', { name: 'Try the demo' })).toBeNull();
    expect(await screen.findByRole('link', { name: 'Cart (0)' })).toBeTruthy();
    expect(urlsRequested(fetchMock, DEMO_PATH)).toHaveLength(1);
  });

  it.each([
    [refusal(429, 'demo-busy', '601'), 'All demos are in use. Try again in about 11 minutes.'],
    [
      refusal(429, 'demo-limit', '30'),
      'You have started several demos from this connection. Try again in about 1 minute.',
    ],
    [refusal(429, 'demo-busy'), 'All demos are in use. Try again later.'],
    [refusal(429, undefined, '5'), 'Too many attempts. Try again in 5 seconds.'],
    [refusal(500), 'The demo could not be started. Try again.'],
  ])('announces why the start failed', async (response, message) => {
    stubDemoShop({ [DEMO_PATH]: () => response.clone() });
    renderApp('/');

    fireEvent.click(await headerButton());

    expect((await screen.findByRole('alert')).textContent).toBe(message);
  });

  it('keeps a refusal in the header out of the row that holds the button', async () => {
    stubDemoShop({ [DEMO_PATH]: () => refusal(500) });
    renderApp('/');
    const button = await headerButton();

    fireEvent.click(button);

    const alert = await within(screen.getByRole('banner')).findByRole('alert');
    expect(screen.getByRole('navigation', { name: 'Main' }).contains(alert)).toBe(false);
    expect(button.parentElement?.contains(alert)).toBe(false);
  });

  it('announces a refusal beside the button on the page', async () => {
    stubDemoShop({ [DEMO_PATH]: () => refusal(500) });
    renderApp('/products/oak-chair');
    await screen.findByRole('heading', { name: 'Oak chair' });
    const main = within(screen.getByRole('main'));
    const button = await main.findByRole('button', { name: 'Try the demo' });

    fireEvent.click(button);

    const alert = await main.findByRole('alert');
    expect(button.parentElement?.contains(alert)).toBe(true);
  });

  it.each([
    [() => problemResponse(500), 'The demo could not be started. Try again.'],
    [
      () => Promise.reject(new TypeError('offline')),
      'The request could not be sent. Check your connection and try again.',
    ],
  ])('announces a session that cannot be read', async (failure, message) => {
    let failing = false;
    const { fetchMock } = stubDemoShop({
      '/api/me': () => (failing ? failure() : jsonResponse(demoVisitorMe)),
    });
    renderApp('/');
    const button = await headerButton();

    failing = true;
    fireEvent.click(button);

    expect((await screen.findByRole('alert')).textContent).toBe(message);
    expect(urlsRequested(fetchMock, DEMO_PATH)).toHaveLength(0);
  });

  it('starts nothing when the visitor turns out to be signed in', async () => {
    const { server, fetchMock } = stubDemoShop();
    renderApp('/');
    const button = await headerButton();

    server.me = { ...customerMe, demoAvailable: true };
    fireEvent.click(button);

    expect(await screen.findByRole('button', { name: 'Sign out' })).toBeTruthy();
    expect(urlsRequested(fetchMock, DEMO_PATH)).toHaveLength(0);
    expect(screen.queryByRole('region', { name: 'Demo' })).toBeNull();
  });

  it('retries once when the first start is refused', async () => {
    let attempts = 0;
    const { server, fetchMock } = stubDemoShop({
      [DEMO_PATH]: () => {
        attempts += 1;
        if (attempts === 1) {
          return problemResponse(403);
        }
        server.me = demoCustomerMe(ENDS_AT);
        return jsonResponse({ endsAt: ENDS_AT }, 201);
      },
    });
    renderApp('/');

    fireEvent.click(await headerButton());

    expect(await screen.findByRole('region', { name: 'Demo' })).toBeTruthy();
    expect(urlsRequested(fetchMock, DEMO_PATH)).toHaveLength(2);
  });

  it('does not retry when the refusal was for being signed in', async () => {
    const { server, fetchMock } = stubDemoShop({
      [DEMO_PATH]: () => {
        server.me = demoCustomerMe(ENDS_AT);
        return problemResponse(403);
      },
    });
    renderApp('/');

    fireEvent.click(await headerButton());

    expect(await screen.findByRole('region', { name: 'Demo' })).toBeTruthy();
    expect(urlsRequested(fetchMock, DEMO_PATH)).toHaveLength(1);
  });

  it('gives up after a second refusal', async () => {
    const { fetchMock } = stubDemoShop({ [DEMO_PATH]: () => problemResponse(403) });
    renderApp('/');

    fireEvent.click(await headerButton());

    expect((await screen.findByRole('alert')).textContent).toBe(
      'You do not have permission to do this.',
    );
    expect(urlsRequested(fetchMock, DEMO_PATH)).toHaveLength(2);
  });
});
