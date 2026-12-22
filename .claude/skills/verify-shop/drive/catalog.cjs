// Anonymous browse: catalog page, search, product page, sign-in prompt.
const { expect, journey, note, shot, apiGet, saveJson } = require('/drive/lib.cjs');

journey('catalog', async ({ page }) => {
  await page.goto('/');
  await expect(page.getByRole('heading', { level: 1, name: 'Products' })).toBeVisible();
  await expect(page.getByRole('article')).toHaveCount(12);
  await shot(page, 'catalog-first-page');

  await page.getByRole('searchbox', { name: 'Search products' }).fill('kettle');
  await page.getByRole('button', { name: 'Search' }).click();
  await expect(page).toHaveURL(/\/\?q=kettle$/);
  await expect(page.getByRole('article')).toHaveCount(1);
  await shot(page, 'search-kettle');

  await page.getByRole('article').getByRole('link', { name: 'Copper Kettle' }).click();
  await expect(page).toHaveURL(/\/products\/copper-kettle$/);
  await expect(page.getByRole('heading', { level: 1, name: 'Copper Kettle' })).toBeVisible();
  await expect(page.getByText('€59.00')).toBeVisible();
  await expect(page.getByText('Sign in to buy')).toBeVisible();
  await shot(page, 'product-anonymous');

  saveJson('api-product', await apiGet(page, '/api/products/copper-kettle'));
  note('catalog journey checked list, search, product page and anonymous buy prompt');
});
