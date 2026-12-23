import { cleanup, render, screen } from '@testing-library/react';
import {
  createMemoryHistory,
  createRootRoute,
  createRouter,
  RouterProvider,
} from '@tanstack/react-router';
import { afterEach, describe, expect, it } from 'vitest';
import type { Picture } from '@/lib/pictures';
import { CatalogBanner } from './CatalogBanner';

afterEach(cleanup);

function renderBanner(picture: Picture | undefined, slugs: Array<string>) {
  const router = createRouter({
    routeTree: createRootRoute({
      component: () => (
        <CatalogBanner picture={picture} categories={slugs.map((slug) => ({ slug }))} />
      ),
    }),
    history: createMemoryHistory(),
  });
  render(<RouterProvider router={router} />);
}

describe('CatalogBanner', () => {
  it('shows the photo and links to the featured category', async () => {
    renderBanner({ small: '/b-640.webp', large: '/b-1024.webp' }, ['garden']);

    const link = await screen.findByRole('link', { name: 'Shop garden' });

    expect(link.getAttribute('href')).toContain('category=garden');
    expect(document.querySelector('img')?.getAttribute('srcset')).toBe(
      '/b-640.webp 640w, /b-1024.webp 1024w',
    );
  });

  it('shows the text alone without a photo, and no link without the category', async () => {
    renderBanner(undefined, ['kitchen']);

    expect(await screen.findByText('Useful things for the garden')).toBeTruthy();
    expect(screen.queryByRole('link')).toBeNull();
    expect(document.querySelector('img')).toBeNull();
  });
});
