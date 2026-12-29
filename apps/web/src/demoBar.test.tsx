import { act, cleanup, fireEvent, screen, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { DEMO_PATH, refusal, stubDemoShop } from '@/test/demoStubs';
import {
  anonymousMe,
  customerMe,
  demoCustomerMe,
  demoVisitorMe,
  ORDER_ID,
  orderOf,
  orderPage,
} from '@/test/fixtures';
import { jsonResponse, urlsRequested } from '@/test/fetchStub';
import { renderApp } from '@/test/renderApp';

const NOW = new Date('2026-12-28T10:00:00Z').getTime();
const MINUTE = 60_000;
const noop = () => {};

function inMinutes(minutes: number): string {
  return new Date(NOW + minutes * MINUTE).toISOString();
}

async function advance(milliseconds: number) {
  await act(() => vi.advanceTimersByTimeAsync(milliseconds));
}

function bar() {
  return screen.getByRole('region', { name: 'Demo' });
}

beforeEach(() => {
  vi.useFakeTimers({ now: NOW });
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('demo bar', () => {
  it('counts the minutes down without announcing them or taking focus', async () => {
    stubDemoShop({}, demoCustomerMe(inMinutes(24)));
    renderApp('/');
    await advance(10);

    expect(bar().textContent).toBe('Demo: 24 minutes left');
    expect(within(bar()).getByRole('status').textContent).toBe('');
    expect(screen.getByText('Demo: 24 minutes left').closest('[aria-live], [role]')).toBe(null);
    expect(document.activeElement).toBe(document.body);

    // One step a minute: React schedules the next tick only after it has rendered the last one.
    for (let minute = 0; minute < 23; minute += 1) {
      await advance(MINUTE);
    }

    expect(bar().textContent).toBe('Demo: 1 minute left');
  });

  it('leaves the end to the server, asking at the end time and then every 30 seconds', async () => {
    const { fetchMock } = stubDemoShop({}, demoCustomerMe(inMinutes(1)));
    renderApp('/');
    await advance(10);
    const asked = () => urlsRequested(fetchMock, '/api/me').length;
    const before = asked();

    await advance(MINUTE);

    expect(bar().textContent).toBe('Demo: less than a minute left');
    expect(asked()).toBe(before + 1);
    await advance(29_000);
    expect(asked()).toBe(before + 1);
    await advance(2000);
    expect(asked()).toBe(before + 2);
  });

  it('waits before asking again when the browser clock is past the end', async () => {
    const { fetchMock } = stubDemoShop({}, demoCustomerMe(inMinutes(-60)));
    renderApp('/');
    await advance(10);
    const before = urlsRequested(fetchMock, '/api/me').length;

    await advance(29_000);
    expect(urlsRequested(fetchMock, '/api/me')).toHaveLength(before);
    await advance(2000);

    expect(urlsRequested(fetchMock, '/api/me')).toHaveLength(before + 1);
    expect(bar().textContent).toBe('Demo: less than a minute left');
  });

  it('says the demo has ended, then starts another without the old data', async () => {
    let orders = [orderOf()];
    const { server, fetchMock } = stubDemoShop(
      {
        '/api/orders': () => jsonResponse(orderPage(orders)),
        [DEMO_PATH]: () => {
          server.me = demoCustomerMe(inMinutes(40));
          orders = [];
          return jsonResponse({ endsAt: inMinutes(40) }, 201);
        },
      },
      demoCustomerMe(inMinutes(1)),
    );
    renderApp('/orders');
    await advance(10);
    expect(screen.getByRole('link', { name: /^View order/ })).toBeTruthy();

    server.me = demoVisitorMe;
    await advance(MINUTE);

    expect(within(bar()).getByRole('status').textContent).toBe('Your demo has ended');
    expect(bar().textContent).not.toContain('left');
    expect(document.activeElement).toBe(bar());

    const restart = within(bar()).getByRole('button', { name: 'Start a new demo' });
    restart.focus();
    fireEvent.click(restart);
    await advance(10);

    expect(urlsRequested(fetchMock, DEMO_PATH)).toHaveLength(1);
    expect(bar().textContent).toBe('Demo: 39 minutes left');
    expect(document.activeElement).toBe(bar());
    expect(screen.getByText('You have no orders yet')).toBeTruthy();
    expect(screen.queryByRole('link', { name: /^View order/ })).toBeNull();
  });

  it('offers no new demo once demos are switched off', async () => {
    const { server } = stubDemoShop({}, demoCustomerMe(inMinutes(1)));
    renderApp('/');
    await advance(10);

    server.me = anonymousMe;
    await advance(MINUTE);

    expect(bar().textContent).toBe('Your demo has ended');
    expect(within(bar()).queryByRole('button')).toBeNull();
  });

  it('is forgotten when a real customer signs in', async () => {
    const { server } = stubDemoShop({}, demoCustomerMe(inMinutes(1)));
    renderApp(`/orders/${ORDER_ID}/missing`);
    await advance(10);

    server.me = customerMe;
    await advance(MINUTE);

    expect(screen.queryByRole('region', { name: 'Demo' })).toBeNull();
  });

  it('forgets a refusal once another start has succeeded', async () => {
    let refuses = true;
    const { server } = stubDemoShop({
      [DEMO_PATH]: () => {
        if (refuses) {
          return refusal(429, 'demo-busy', '1500');
        }
        server.me = demoCustomerMe(inMinutes(1));
        return jsonResponse({ endsAt: inMinutes(1) }, 201);
      },
    });
    renderApp('/products/oak-chair');
    await advance(10);
    const header = within(screen.getByRole('banner'));
    const page = within(screen.getByRole('main'));
    fireEvent.click(header.getByRole('button', { name: 'Try the demo' }));
    await advance(10);
    expect(header.getByRole('alert').textContent).toContain('All demos are in use.');

    refuses = false;
    fireEvent.click(page.getByRole('button', { name: 'Try the demo' }));
    await advance(10);
    server.me = demoVisitorMe;
    await advance(MINUTE);

    expect(within(bar()).getByRole('status').textContent).toBe('Your demo has ended');
    expect(header.queryByRole('alert')).toBeNull();
  });

  it('forgets a refusal as soon as another start begins', async () => {
    let starts = 0;
    stubDemoShop({
      [DEMO_PATH]: () => {
        starts += 1;
        return starts === 1 ? refusal(429, 'demo-busy') : new Promise<Response>(noop);
      },
    });
    renderApp('/products/oak-chair');
    await advance(10);
    const header = within(screen.getByRole('banner'));
    fireEvent.click(header.getByRole('button', { name: 'Try the demo' }));
    await advance(10);

    fireEvent.click(within(screen.getByRole('main')).getByRole('button', { name: 'Try the demo' }));
    await advance(10);

    expect(header.queryByRole('alert')).toBeNull();
  });
});
