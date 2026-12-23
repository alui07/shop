import type { Locator, Page } from '@playwright/test';
import { expect, test } from './support/test';
import { collectBrowserDiagnostics, settle } from './support/csp';
import {
  headerLink,
  openCatalog,
  pageTitle,
  productCards,
  storeName,
  wordmark,
} from './support/catalog';

const categories = [
  ['Kitchen', 'kitchen'],
  ['Garden', 'garden'],
  ['Home Office', 'home-office'],
  ['Outdoor', 'outdoor'],
  ['Lighting', 'lighting'],
  ['Bath', 'bath'],
] as const;

const currentHeaderLinks = (page: Page) =>
  page.getByRole('banner').locator('a[aria-current]:not([aria-current="false"])');

// The banner has no landmark or heading of its own; its category link is the only one in main.
const bannerLink = (page: Page) => page.getByRole('main').locator('a[href^="/?category="]');

const headerSearchbox = (page: Page) =>
  page.getByRole('banner').getByRole('searchbox', { name: 'Search products' });

const naturalWidthOf = (image: Locator) =>
  image.evaluate((element) => ('naturalWidth' in element ? Number(element.naturalWidth) : 0));

async function tabTo(page: Page, target: Locator): Promise<void> {
  const maxTabs = 40;
  for (let tab = 0; tab < maxTabs; tab += 1) {
    await page.keyboard.press('Tab');
    if (await target.evaluate((element) => element === document.activeElement)) {
      return;
    }
  }
  await expect(target).toBeFocused();
}

// The best contrast of any outline or shadow colour against the nearest painted ancestor. A canvas
// turns every CSS colour syntax into sRGB and blends translucent colours over the panel.
const focusIndicatorContrast = (target: Locator) =>
  target.evaluate((element) => {
    const context = document.createElement('canvas').getContext('2d');
    if (!context) {
      return 0;
    }
    const isTransparent = (colour: string) => {
      context.clearRect(0, 0, 1, 1);
      context.fillStyle = colour;
      context.fillRect(0, 0, 1, 1);
      return context.getImageData(0, 0, 1, 1).data[3] === 0;
    };
    let panel = element.parentElement;
    while (panel && isTransparent(getComputedStyle(panel).backgroundColor)) {
      panel = panel.parentElement;
    }
    const background = panel ? getComputedStyle(panel).backgroundColor : 'white';
    const luminanceOver = (colour: string) => {
      for (const layer of [background, colour]) {
        context.fillStyle = layer;
        context.fillRect(0, 0, 1, 1);
      }
      const [red = 0, green = 0, blue = 0] = [...context.getImageData(0, 0, 1, 1).data]
        .slice(0, 3)
        .map((channel) => {
          const value = channel / 255;
          return channel <= 10 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
        });
      return 0.2126 * red + 0.7152 * green + 0.0722 * blue;
    };

    const style = getComputedStyle(element);
    const outlined = style.outlineStyle !== 'none' && Number.parseFloat(style.outlineWidth) > 0;
    const shadowColours = style.boxShadow
      .split(/,(?![^(]*\))/)
      .filter((shadow) => /[1-9][\d.]*px/.test(shadow))
      .flatMap((shadow) => /[a-z]+\([^)]*\)/.exec(shadow) ?? []);
    const colours = [...(outlined ? [style.outlineColor] : []), ...shadowColours];

    const behind = luminanceOver(background);
    return Math.max(
      0,
      ...colours.map((colour) => {
        const indicator = luminanceOver(colour);
        return (Math.max(indicator, behind) + 0.05) / (Math.min(indicator, behind) + 0.05);
      }),
    );
  });

test('the served document names the store before any script runs', async ({ request }) => {
  const response = await request.get('/');

  expect(await response.text()).toMatch(/<title>[^<]*Pell &amp; Marsh[^<]*<\/title>/);
});

test('the wordmark leads home and the footer names the store', async ({ page }) => {
  await page.goto('/products/oak-desk');
  await expect(page.getByRole('contentinfo')).toContainText(storeName);

  await wordmark(page).click();

  await expect(page).toHaveURL(/\/$/);
  await expect(page).toHaveTitle(pageTitle('All products'));
});

test.describe('header search', () => {
  test('searches from a product page', async ({ page }) => {
    await page.goto('/products/oak-desk');

    await headerSearchbox(page).fill('kettle');
    await headerSearchbox(page).press('Enter');

    await expect(page).toHaveURL(/\/\?q=kettle$/);
    await expect(
      page.getByRole('heading', { level: 1, name: 'Products matching "kettle"', exact: true }),
    ).toBeVisible();
    await expect(productCards(page)).toHaveCount(1);
    await expect(headerSearchbox(page)).toHaveValue('kettle');
  });

  test('keeps the category and sort on the catalog, and the focus', async ({ page }) => {
    await openCatalog(page, '?category=kitchen&sort=price_asc');

    await headerSearchbox(page).fill('kettle');
    await headerSearchbox(page).press('Enter');

    await expect(productCards(page)).toHaveCount(1);
    const url = new URL(page.url());
    expect(Object.fromEntries(url.searchParams)).toEqual({
      q: 'kettle',
      category: 'kitchen',
      sort: 'price_asc',
    });
    await expect(headerSearchbox(page)).toBeFocused();
  });

  test('offers all categories when a category search finds nothing', async ({ page }) => {
    await openCatalog(page, '?q=kettle&category=garden');
    await expect(page.getByText('No products match')).toBeVisible();

    const name = 'Search all categories';
    await page.getByRole('link', { name }).or(page.getByRole('button', { name })).click();

    await expect(page).toHaveURL(/\/\?q=kettle$/);
    await expect(productCards(page)).toHaveCount(1);
  });
});

test.describe('header categories', () => {
  test('link to each category from a product page, none marked current', async ({ page }) => {
    await page.goto('/products/oak-desk');

    for (const [name, slug] of categories) {
      await expect(headerLink(page, name)).toHaveAttribute('href', `/?category=${slug}`);
    }
    await expect(headerLink(page, 'All products')).toHaveAttribute('href', '/');
    await expect(currentHeaderLinks(page)).toHaveCount(0);

    await headerLink(page, 'Garden').click();

    await expect(page).toHaveURL(/\/\?category=garden$/);
    await expect(currentHeaderLinks(page)).toHaveText(['Garden']);
  });

  for (const [query, current] of [
    ['', 'All products'],
    ['?page=2', 'All products'],
    ['?q=kettle', 'All products'],
    ['?category=kitchen', 'Kitchen'],
    ['?category=kitchen&q=kettle&sort=price_asc', 'Kitchen'],
  ] as const) {
    test(`mark only ${current} as current on /${query}`, async ({ page }) => {
      await openCatalog(page, query);
      await expect(headerLink(page, 'Bath')).toBeAttached();

      await expect(currentHeaderLinks(page)).toHaveText([current]);
    });
  }

  test('bring the current one into view on a phone', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    await openCatalog(page, '?category=outdoor');

    await expect(headerLink(page, 'Outdoor')).toBeInViewport({ ratio: 1 });
    await expect(headerLink(page, 'All products')).not.toBeInViewport();
  });

  test('bring the new one into view after the row was scrolled away', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    await openCatalog(page);
    await headerLink(page, 'Outdoor').scrollIntoViewIfNeeded();
    await expect(headerLink(page, 'All products')).not.toBeInViewport();
    await page.route('**/api/products?*', async (route) => {
      await new Promise((resolve) => {
        setTimeout(resolve, 500);
      });
      await route.continue();
    });

    await page.getByRole('main').getByRole('link', { name: 'Shop garden' }).click();
    await expect(
      page.getByRole('heading', { level: 1, name: 'Garden products', exact: true }),
    ).toBeVisible();
    await settle(page);

    await expect(headerLink(page, 'Garden')).toBeInViewport({ ratio: 1 });
  });

  test('are left out when they cannot be loaded outside the catalog', async ({ page }) => {
    await page.route('**/api/categories', (route) => route.fulfill({ status: 503 }));

    await page.goto('/products/oak-desk');
    await expect(page.getByRole('heading', { level: 1, name: 'Oak Desk' })).toBeVisible();
    await settle(page);

    await expect(headerLink(page, 'Kitchen')).toHaveCount(0);
    await expect(wordmark(page)).toBeVisible();
  });

  test('and the search are not on the admin pages', async ({ page }) => {
    await page.goto('/admin');
    await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
    await settle(page);

    await expect(page.getByRole('banner').getByRole('search')).toHaveCount(0);
    await expect(headerLink(page, 'Kitchen')).toHaveCount(0);
  });
});

test.describe('catalog heading and page title', () => {
  for (const [query, heading] of [
    ['', 'All products'],
    ['?page=2', 'All products'],
    ['?sort=price_asc', 'All products'],
    ['?category=home-office', 'Home Office products'],
    ['?q=kettle', 'Products matching "kettle"'],
    ['?category=kitchen&q=kettle', 'Kitchen products matching "kettle"'],
    ['?category=no-such-category', 'Products'],
  ] as const) {
    test(`on /${query} read ${heading}`, async ({ page }) => {
      await page.goto(`/${query}`);

      await expect(
        page.getByRole('heading', { level: 1, name: heading, exact: true }),
      ).toBeVisible();
      await expect(page).toHaveTitle(pageTitle(heading));
    });
  }

  test('an unknown category shows the empty state', async ({ page }) => {
    await page.goto('/?category=no-such-category');

    await expect(page.getByText('No products match')).toBeVisible();
    await expect(productCards(page)).toHaveCount(0);
  });
});

test.describe('banner', () => {
  test('shows on the bare catalog', async ({ page }) => {
    await openCatalog(page);

    await expect(bannerLink(page)).toBeVisible();
  });

  test('leaves room for products on the first phone screen', async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 664 });
    await openCatalog(page);

    await expect(productCards(page).first().locator('img')).toBeInViewport({ ratio: 0.5 });
  });

  test('keeps its text and link inside a phone screen at double text size', async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    await openCatalog(page);
    await page.evaluate(() => {
      document.documentElement.style.fontSize = '200%';
    });

    for (const content of [bannerLink(page), page.getByText('Useful things for the garden')]) {
      const right = () =>
        content.evaluate((element) => element.getBoundingClientRect().left + element.scrollWidth);
      await expect.poll(right).toBeLessThanOrEqual(320);
    }
  });

  test('shows a focus indicator on its link that stands out from the panel', async ({ page }) => {
    await openCatalog(page);
    const link = page.getByRole('main').getByRole('link', { name: 'Shop garden' });
    await expect(link).toBeVisible();

    await tabTo(page, link);

    await expect.poll(() => focusIndicatorContrast(link)).toBeGreaterThanOrEqual(3);
  });

  for (const query of ['?page=2', '?sort=name', '?category=kitchen', '?q=kettle']) {
    test(`is absent on /${query}`, async ({ page }) => {
      await openCatalog(page, query);

      await expect(productCards(page).first()).toBeVisible();
      await expect(bannerLink(page)).toHaveCount(0);
    });
  }
});

test('an anonymous fake payment page has no store header, footer or name', async ({ page }) => {
  await page.goto('/fake-psp/no-such-token');
  await expect(page.getByRole('heading', { level: 1 })).toBeVisible();

  await expect(page.getByRole('banner')).toHaveCount(0);
  await expect(page.getByRole('contentinfo')).toHaveCount(0);
  await expect(page).not.toHaveTitle(new RegExp(storeName));
});

test('the watering can picture loads without a CSP violation', async ({ page }) => {
  const diagnostics = await collectBrowserDiagnostics(page);
  await page.goto('/products/watering-can');
  const picture = page.getByRole('main').getByRole('img', { name: 'Watering Can' });
  await expect.poll(() => naturalWidthOf(picture)).toBeGreaterThan(0);

  await openCatalog(page, '?q=watering');
  const card = productCards(page).filter({ hasText: 'Watering Can' });
  await expect.poll(() => naturalWidthOf(card.locator('img'))).toBeGreaterThan(0);
  await settle(page);

  expect(diagnostics.cspViolations).toEqual([]);
});
