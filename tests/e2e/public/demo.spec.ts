import { expect, test } from '@playwright/test';
import { apiFetch, fetchMe, signOutButton } from '../specs/support/auth';
import { collectBrowserDiagnostics, settle } from '../specs/support/csp';
import {
  buyAndPay,
  demoBar,
  emailPreview,
  headerTryDemo,
  startDemoFromHeader,
} from '../specs/support/demo';
import { origin } from './env';

// A visitor on the public listener. The file name sorts before edge.spec.ts, whose checkout flood uses up
// this address's allowance for a minute. One demo per run: an address gets 10 an hour, repeated local runs included.

test('a visitor starts a demo, buys, pays, sees the email preview and gets no admin API', async ({
  page,
}) => {
  test.setTimeout(120_000);
  const diagnostics = await collectBrowserDiagnostics(page);

  await startDemoFromHeader(page);
  const me = await fetchMe(page);
  expect(me.roles).toEqual(['customer']);

  const orderId = await buyAndPay(page, 'oak-desk');
  await expect(demoBar(page)).toBeVisible();
  await expect(emailPreview(page)).toContainText(orderId);
  await expect(emailPreview(page)).toContainText(me.email ?? '');

  expect((await apiFetch(page, '/api/admin/products')).status).toBe(404);

  await signOutButton(page).click();
  await expect(page).toHaveURL(`${origin}/`);
  await expect(headerTryDemo(page)).toBeVisible();

  await settle(page);
  expect(diagnostics.cspViolations).toEqual([]);
  expect(diagnostics.pageErrors).toEqual([]);
});
