// Admin creates an active product, sets stock, sees it in the public catalog and in the audit log.
const { expect, journey, note, shot, signIn, apiGet, saveJson } = require('/drive/lib.cjs');

journey('admin-product', async ({ page }) => {
  await signIn(page, 'admin');
  const suffix = Date.now().toString(36);
  const slug = `verify-lamp-${suffix}`;
  const name = `Verify Lamp ${suffix}`;

  await page.goto('/admin');
  await expect(page.getByRole('heading', { level: 1, name: 'Admin products' })).toBeVisible();
  await page.getByRole('link', { name: 'New product' }).click();
  await expect(page.getByRole('heading', { level: 1, name: 'New product' })).toBeVisible();
  await page.getByLabel('Slug').fill(slug);
  await page.getByLabel('Name').fill(name);
  await page.getByLabel('Description').fill('Created by the verify-shop admin journey.');
  await page.getByLabel('Price (EUR)').fill('14.50');
  await page.getByLabel('Category').selectOption({ label: 'Garden' });
  await page.getByLabel('Active').check();
  await shot(page, 'new-product-form');
  await page.getByRole('button', { name: 'Create product' }).click();
  await expect(page.getByRole('heading', { level: 1, name: 'Edit product' })).toBeVisible();
  await expect(page.getByText('Product saved')).toBeVisible();
  const productId = page.url().split('/').pop();

  await page.getByLabel('On hand').fill('5');
  await page.getByRole('button', { name: 'Save stock' }).click();
  await expect(page.getByText('Stock saved')).toBeVisible();
  await shot(page, 'edit-product-stocked');

  await page.goto(`/admin?q=${slug}`);
  await expect(page.getByRole('row', { name: new RegExp(name) }).getByRole('cell', { name: '5', exact: true })).toBeVisible();
  await shot(page, 'admin-table-row');

  // The public catalog cache is cleared by a pub/sub message a moment after the write.
  await expect(async () => {
    await page.goto(`/products/${slug}`);
    await expect(page.getByRole('heading', { level: 1, name })).toBeVisible({ timeout: 1000 });
  }).toPass({ timeout: 10_000 });
  await expect(page.getByText('€14.50')).toBeVisible();
  await shot(page, 'public-product-page');

  await page.goto('/admin/audit');
  await expect(page.getByRole('heading', { level: 1, name: 'Audit log' })).toBeVisible();
  const rows = page.getByRole('row').filter({ has: page.locator(`a[href="/admin/products/${productId}"]`) });
  await expect(rows.filter({ hasText: 'product.created' }).first()).toBeVisible();
  await expect(rows.filter({ hasText: 'stock.set' }).first()).toBeVisible();
  await shot(page, 'audit-log');

  saveJson('api-admin-product', await apiGet(page, `/api/admin/products/${productId}`));
  note(`product ${productId} (${slug}) created active with stock 5`);
});
