// Status page and the signed-in header: the smallest end-to-end check that web, API and Keycloak work.
const { expect, journey, shot, signIn, apiGet, saveJson } = require('/drive/lib.cjs');

journey('status', async ({ page }) => {
  await page.goto('/status');
  await expect(page.getByRole('heading', { level: 1, name: 'API status' })).toBeVisible();
  await shot(page, 'status-anonymous');
  saveJson('api-status', await apiGet(page, '/api/status'));

  await signIn(page, 'customer');
  const me = await apiGet(page, '/api/me');
  saveJson('api-me', { authenticated: me.body.authenticated, roles: me.body.roles });
  expect(me.body.roles).toContain('customer');
  await page.getByRole('button', { name: 'Sign out' }).click();
  await expect(page.getByRole('banner').getByRole('link', { name: 'Sign in' })).toBeVisible();
  await shot(page, 'signed-out');
});
