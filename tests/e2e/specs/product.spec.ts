import { expect, test } from './support/test';
import { openCatalog, pageTitle, productCards } from './support/catalog';

test('a product page opens from a card and the browser back button restores the search', async ({
  page,
}) => {
  await openCatalog(page, '?q=kettle');

  await productCards(page).getByRole('link', { name: 'Copper Kettle' }).click();

  await expect(page).toHaveURL(/\/products\/copper-kettle$/);
  await expect(page.getByRole('heading', { level: 1, name: 'Copper Kettle' })).toBeVisible();
  await expect(page).toHaveTitle(pageTitle('Copper Kettle'));
  await expect(page.getByText('€59.00')).toBeVisible();
  await expect(page.getByRole('main').getByText('Kitchen', { exact: true })).toBeVisible();
  await expect(page.getByText('Stovetop kettle with a stay-cool handle')).toBeVisible();

  await page.goBack();

  await expect(page).toHaveURL(/\/\?q=kettle$/);
  await expect(page.getByRole('searchbox', { name: 'Search products' })).toHaveValue('kettle');
  await expect(productCards(page)).toHaveCount(1);
});

test('the back to products link returns to the catalog', async ({ page }) => {
  await page.goto('/products/oak-desk');
  await expect(page.getByRole('heading', { level: 1, name: 'Oak Desk' })).toBeVisible();

  await page.getByRole('link', { name: 'Back to products' }).click();

  await expect(page.getByRole('heading', { level: 1, name: 'Products' })).toBeVisible();
});

test('the browser back button returns to the same place in the list', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await openCatalog(page);
  const card = productCards(page).nth(8).getByRole('link');
  await card.scrollIntoViewIfNeeded();
  const scrollTop = () => page.evaluate(() => Math.round(window.scrollY));
  const before = await scrollTop();
  expect(before).toBeGreaterThan(400);

  await card.click();
  await expect(page.getByRole('link', { name: 'Back to products' })).toBeVisible();
  expect(await scrollTop()).toBe(0);
  await page.goBack();

  await expect(productCards(page)).toHaveCount(12);
  await expect.poll(async () => Math.abs((await scrollTop()) - before)).toBeLessThanOrEqual(2);
});

test('the back to products link keeps the filters, also after a reload', async ({ page }) => {
  await openCatalog(page, '?category=garden&sort=price_desc');
  await productCards(page).first().getByRole('link').click();
  const back = page.getByRole('link', { name: 'Back to products' });
  await expect(back).toBeVisible();
  await page.reload();

  await back.click();

  await expect(page).toHaveURL(/\/\?category=garden&sort=price_desc$/);
  await expect(
    page.getByRole('heading', { level: 1, name: 'Garden products', exact: true }),
  ).toBeVisible();
});

test('the category on a product page leads to its products', async ({ page }) => {
  await page.goto('/products/oak-desk');

  await page.getByRole('main').getByRole('link', { name: 'Home Office' }).click();

  await expect(page).toHaveURL(/\/\?category=home-office$/);
});

test('an unknown product shows product not found', async ({ page }) => {
  await page.goto('/products/no-such-product');

  await expect(page.getByRole('heading', { level: 1, name: 'Product not found' })).toBeVisible();
  await expect(page).toHaveTitle(pageTitle('Product not found'));
  await expect(page.getByRole('link', { name: 'Back to products' })).toBeVisible();
});

test('an unknown route shows page not found', async ({ page }) => {
  const response = await page.goto('/some/client/route');

  expect(response?.status()).toBe(200);
  await expect(page.getByRole('heading', { level: 1, name: 'Page not found' })).toBeVisible();
  await expect(page).toHaveTitle(pageTitle('Page not found'));
});
