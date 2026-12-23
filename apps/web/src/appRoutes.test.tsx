import { cleanup, fireEvent, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { categories, oakChair, productPage } from '@/test/fixtures';
import { jsonResponse, stubFetch } from '@/test/fetchStub';
import { renderApp } from '@/test/renderApp';

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

function stubShop() {
  stubFetch({
    '/api/status': () => jsonResponse({ status: 'ok', version: '1.2.3' }),
    '/api/categories': () => jsonResponse(categories),
    '/api/products': () => jsonResponse(productPage([oakChair])),
  });
}

describe('status route', () => {
  it('shows the API status at /status', async () => {
    stubShop();
    renderApp('/status');

    expect((await screen.findByRole('heading', { level: 1 })).textContent).toBe('API status');
    expect((await screen.findByText('1.2.3')).tagName).toBe('DD');
    expect(document.title).toBe('API status | Pell & Marsh');
  });
});

describe('unknown routes', () => {
  it('shows a page not found message', async () => {
    stubShop();
    renderApp('/nowhere');

    expect((await screen.findByRole('heading', { level: 1 })).textContent).toBe('Page not found');
    expect(document.title).toBe('Page not found | Pell & Marsh');
  });
});

describe('site navigation', () => {
  it('moves between the catalog and the status page and marks the current link', async () => {
    stubShop();
    const router = renderApp('/');
    const header = await screen.findByRole('banner');

    const allProducts = () => within(header).getByRole('link', { name: 'All products' });
    expect(allProducts().getAttribute('aria-current')).toBe('page');
    expect(within(header).queryByRole('link', { name: 'Status' })).toBeNull();
    fireEvent.click(within(screen.getByRole('contentinfo')).getByRole('link', { name: 'Status' }));
    await waitFor(() => expect(router.state.location.pathname).toBe('/status'));
    expect(allProducts().getAttribute('aria-current')).toBeNull();

    fireEvent.click(screen.getByRole('link', { name: 'Pell & Marsh' }));
    await waitFor(() => expect(router.state.location.pathname).toBe('/'));
  });
});
