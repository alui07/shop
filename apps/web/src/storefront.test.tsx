import { act, cleanup, fireEvent, screen, waitFor, within } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  adminMe,
  categories,
  customerMe,
  oakChair,
  oakChairDetail,
  productPage,
} from '@/test/fixtures';
import { jsonResponse, problemResponse, stubFetch, urlsRequested } from '@/test/fetchStub';
import type { Responder } from '@/test/fetchStub';
import { renderApp } from '@/test/renderApp';

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

function stubShop(extra: Record<string, Responder> = {}) {
  return stubFetch({
    '/api/categories': () => jsonResponse(categories),
    '/api/products': () => jsonResponse(productPage([oakChair])),
    '/api/products/oak-chair': () => jsonResponse(oakChairDetail),
    ...extra,
  });
}

const header = () => screen.getByRole('banner');
const searchbox = () =>
  within(header()).getByRole<HTMLInputElement>('searchbox', { name: 'Search products' });

async function currentLinks() {
  await within(await screen.findByRole('banner')).findByRole('link', { name: 'Lamps' });
  return [...header().querySelectorAll('a[aria-current]')].map((link) => link.textContent);
}

async function heading() {
  return (await screen.findByRole('heading', { level: 1 })).textContent;
}

describe('header search', () => {
  it('searches the catalog from another page', async () => {
    stubShop();
    const router = renderApp('/products/oak-chair');
    await screen.findByRole('heading', { name: 'Oak chair' });

    fireEvent.change(searchbox(), { target: { value: ' oak ' } });
    fireEvent.submit(within(header()).getByRole('search'));

    await waitFor(() => expect(router.state.location.href).toBe('/?q=oak'));
    expect(searchbox().value).toBe('oak');
  });

  it('keeps focus in the input while the query changes', async () => {
    stubShop();
    const router = renderApp('/?category=lamps&sort=price_asc');
    await screen.findByRole('article');
    const input = searchbox();

    input.focus();
    fireEvent.change(input, { target: { value: 'oak' } });
    fireEvent.submit(within(header()).getByRole('search'));

    await waitFor(() =>
      expect(router.state.location.href).toBe('/?category=lamps&sort=price_asc&q=oak'),
    );
    expect(searchbox()).toBe(input);
    expect(document.activeElement).toBe(input);
  });

  it('is left out on admin pages, with the categories', async () => {
    const fetchMock = stubShop({ '/api/me': () => jsonResponse(adminMe) });
    renderApp('/admin/nowhere');
    await screen.findByRole('link', { name: 'Admin' });

    expect(within(header()).queryByRole('search')).toBeNull();
    expect(screen.queryByRole('navigation', { name: 'Categories' })).toBeNull();
    expect(urlsRequested(fetchMock, '/api/categories')).toEqual([]);
  });
});

describe('header categories', () => {
  it.each([
    ['/', ['All products']],
    ['/?q=oak&page=2', ['All products']],
    ['/?category=lamps&q=oak', ['Lamps']],
    ['/?category=nowhere', []],
    ['/products/oak-chair', []],
  ])('on %s marks %j as current', async (path, expected) => {
    stubShop();
    renderApp(path);

    expect(await currentLinks()).toEqual(expected);
  });

  it('centre the current one in the row once its width is known', async () => {
    const resized: Array<() => void> = [];
    vi.stubGlobal(
      'ResizeObserver',
      class {
        constructor(callback: () => void) {
          resized.push(callback);
        }
        observe = vi.fn();
        disconnect = vi.fn();
      },
    );
    stubShop();
    renderApp('/?category=lamps');
    await currentLinks();
    const link = within(header()).getByRole('link', { name: 'Lamps' });
    const row = within(header()).getByRole('list');
    vi.spyOn(link, 'offsetLeft', 'get').mockReturnValue(500);
    vi.spyOn(link, 'offsetWidth', 'get').mockReturnValue(60);
    vi.spyOn(row, 'clientWidth', 'get').mockReturnValue(300);

    resized.forEach((callback) => callback());

    expect(row.scrollLeft).toBe(380);
  });

  it('are hidden when they cannot be loaded outside the catalog', async () => {
    vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    stubShop({ '/api/categories': () => problemResponse(404) });
    renderApp('/products/oak-chair');
    await screen.findByRole('heading', { name: 'Oak chair' });

    await waitFor(() =>
      expect(screen.queryByRole('navigation', { name: 'Categories' })).toBeNull(),
    );
  });
});

describe('categories after a failed refetch', () => {
  it('stay on screen', async () => {
    let fail = false;
    stubShop({
      '/api/categories': () => (fail ? problemResponse(503) : jsonResponse(categories)),
    });
    const router = renderApp('/');
    await screen.findByRole('link', { name: 'Lamps' });
    const { queryClient } = router.options.context;

    fail = true;
    await act(() => queryClient.refetchQueries({ queryKey: ['categories'] }));

    expect(queryClient.getQueryState(['categories'])?.status).toBe('error');
    expect(within(header()).getByRole('link', { name: 'Lamps' })).toBeTruthy();
  });
});

describe('catalog heading and banner', () => {
  it('shows the banner on the bare catalog only', async () => {
    stubShop();
    renderApp('/');
    expect(await screen.findByText('Useful things for the garden')).toBeTruthy();
    cleanup();

    stubShop();
    renderApp('/?sort=name');
    await screen.findByRole('article');
    expect(screen.queryByText('Useful things for the garden')).toBeNull();
  });

  it('names the category and query in the heading and title', async () => {
    stubShop();
    renderApp('/?category=lamps&q=oak');

    expect(await heading()).toBe('Lamps products matching "oak"');
    expect(document.title).toBe('Lamps products matching "oak" | Pell & Marsh');
    expect(screen.getByRole('status').textContent).toBe('1 product');
  });

  it('offers all categories when a search in a category finds nothing', async () => {
    stubShop({ '/api/products': () => jsonResponse(productPage([], { totalPages: 0 })) });
    const router = renderApp('/?q=oak&category=lamps');

    fireEvent.click(await screen.findByRole('link', { name: 'Search all categories' }));

    await waitFor(() => expect(router.state.location.href).toBe('/?q=oak'));
    expect(await screen.findByRole('link', { name: 'View all products' })).toBeTruthy();
  });
});

describe('after adding to the cart', () => {
  it('links to the cart and updates the header count', async () => {
    const line = {
      productSlug: 'oak-chair',
      name: 'Oak chair',
      unitPrice: oakChair.price,
      quantity: 1,
      lineTotal: oakChair.price,
      available: true,
    };
    stubShop({
      '/api/me': () => jsonResponse(customerMe),
      '/api/cart': () =>
        jsonResponse({ version: 1, lines: [], itemCount: 0, total: oakChair.price }),
      '/api/cart/lines/oak-chair/additions': () =>
        jsonResponse({ version: 2, lines: [line], itemCount: 1, total: oakChair.price }),
    });
    renderApp('/products/oak-chair');
    expect((await screen.findByRole('link', { name: 'Cart (0)' })).innerHTML).not.toContain(
      'transition',
    );

    fireEvent.click(await screen.findByRole('button', { name: 'Add to cart' }));

    expect((await screen.findByRole('link', { name: 'View cart' })).getAttribute('href')).toBe(
      '/cart',
    );
    expect(screen.getByRole('link', { name: 'Cart (1)' }).innerHTML).toContain('transition');
  });
});

describe('fake payment provider shell', () => {
  it('has no store header, footer or name', async () => {
    stubShop({ '/api/me': () => jsonResponse(customerMe) });
    renderApp('/fake-psp/tok_1/more');

    expect(await heading()).toBe('Page not found');
    expect(document.title).toBe('Page not found');
    expect(screen.getByRole('main')).toBeTruthy();
    expect(screen.queryByRole('banner')).toBeNull();
    expect(screen.queryByRole('contentinfo')).toBeNull();
  });
});

function stubPhone(matches: boolean) {
  vi.stubGlobal('matchMedia', (query: string) =>
    Object.assign(new EventTarget(), { matches, media: query }),
  );
}

/** Header controls in DOM order, which is also the order they are shown in. */
function headerControls() {
  const topRow = header().firstElementChild;
  return [...(topRow?.querySelectorAll('a, input, button') ?? [])]
    .map((control) => control.getAttribute('aria-label') ?? control.textContent)
    .map((name) => name || 'search box');
}

describe('header order', () => {
  it.each([
    [true, ['Pell & Marsh', 'Cart (0)', 'search box', 'Search', 'Orders', 'Admin', 'Sign out']],
    [false, ['Pell & Marsh', 'search box', 'Search', 'Orders', 'Admin', 'Sign out', 'Cart (0)']],
  ])('with phone width %s puts each control once, in reading order', async (phone, expected) => {
    stubPhone(phone);
    stubShop({
      '/api/me': () => jsonResponse(adminMe),
      '/api/cart': () =>
        jsonResponse({ version: 1, lines: [], itemCount: 0, total: oakChair.price }),
    });
    renderApp('/');
    await screen.findByRole('link', { name: 'Cart (0)' });

    expect(headerControls()).toEqual(expected);
  });

  it('puts Sign in beside the wordmark on phones, without an empty navigation', async () => {
    stubPhone(true);
    stubShop({ '/api/me': () => problemResponse(401) });
    renderApp('/');
    await screen.findByRole('link', { name: 'Sign in' });

    expect(headerControls()).toEqual(['Pell & Marsh', 'Sign in', 'search box', 'Search']);
    expect(screen.queryByRole('navigation', { name: 'Main' })).toBeNull();
  });
});

describe('content width', () => {
  it.each([
    ['/status', true],
    ['/admin/nowhere', true],
    ['/', false],
  ])('on %s is narrow: %s', async (path, narrow) => {
    stubShop({
      '/api/me': () => jsonResponse(adminMe),
      '/api/status': () => jsonResponse({ status: 'ok', version: '1' }),
    });
    renderApp(path);

    expect((await screen.findByRole('main')).classList.contains('max-w-6xl')).toBe(narrow);
  });
});
