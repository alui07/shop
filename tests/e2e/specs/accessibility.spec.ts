import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { expect, test } from './support/test';
import { headerLink, openCatalog, productCards, sidewaysOverflow } from './support/catalog';

const wcagTags = ['wcag2a', 'wcag2aa', 'wcag21aa', 'wcag22aa'];

async function violationsOn(page: Page) {
  const results = await new AxeBuilder({ page }).withTags(wcagTags).analyze();
  return results.violations;
}

for (const width of [320, 1280]) {
  test.describe(`at ${width}px`, () => {
    test.use({ viewport: { width, height: 800 } });

    test('the catalog with results has no accessibility violations', async ({ page }) => {
      await openCatalog(page);
      await expect(productCards(page)).toHaveCount(12);
      await expect(headerLink(page, 'Kitchen')).toBeAttached();

      expect(await violationsOn(page)).toEqual([]);
    });

    test('a product page has no accessibility violations', async ({ page }) => {
      await page.goto('/products/oak-desk');
      await expect(page.getByRole('heading', { level: 1, name: 'Oak Desk' })).toBeVisible();
      await expect(headerLink(page, 'Kitchen')).toBeAttached();

      expect(await violationsOn(page)).toEqual([]);
    });
  });
}

test.describe('at 320px the page does not scroll sideways', () => {
  test.use({ viewport: { width: 320, height: 640 } });

  for (const [name, path, heading] of [
    ['the catalog', '/', 'All products'],
    ['a product page', '/products/oak-desk', 'Oak Desk'],
    ['a long unbroken search', `/?q=${'x'.repeat(100)}`, 'Products matching'],
  ] as const) {
    test(`on ${name}`, async ({ page }) => {
      await page.goto(path);
      await expect(page.getByRole('heading', { level: 1, name: heading })).toBeVisible();
      await expect(headerLink(page, 'Kitchen')).toBeAttached();

      expect(await sidewaysOverflow(page)).toBeLessThanOrEqual(0);
    });
  }
});

test('the empty catalog result has no accessibility violations', async ({ page }) => {
  await openCatalog(page, '?q=zzzzqx');
  await expect(page.getByText('No products match')).toBeVisible();

  expect(await violationsOn(page)).toEqual([]);
});

test('product not found has no accessibility violations', async ({ page }) => {
  await page.goto('/products/no-such-product');
  await expect(page.getByRole('heading', { level: 1, name: 'Product not found' })).toBeVisible();

  expect(await violationsOn(page)).toEqual([]);
});

test('the healthy status page has no accessibility violations', async ({ page }) => {
  await page.goto('/status');
  await expect(page.locator('dd').nth(0)).toHaveText('ok');

  expect(await violationsOn(page)).toEqual([]);
});

test('the status page API unavailable state has no accessibility violations', async ({ page }) => {
  await page.route('**/api/status', (route) => route.abort());
  await page.goto('/status');
  await expect(page.getByRole('alert')).toHaveText('API unavailable');

  expect(await violationsOn(page)).toEqual([]);
});
