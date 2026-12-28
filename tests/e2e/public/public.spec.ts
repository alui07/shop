import { expect, test } from '@playwright/test';
import { naturalWidthOf, openCatalog, productCards } from '../specs/support/catalog';

test('a visitor browses the catalog and opens a product', async ({ page }) => {
  await openCatalog(page);
  await expect(productCards(page).first()).toBeVisible();
  await expect
    .poll(() => naturalWidthOf(productCards(page).locator('img').first()))
    .toBeGreaterThan(0);

  await openCatalog(page, '?q=oak');
  await page.getByRole('link', { name: 'Oak Desk', exact: true }).click();
  await expect(page.getByRole('heading', { level: 1, name: 'Oak Desk' })).toBeVisible();
});
