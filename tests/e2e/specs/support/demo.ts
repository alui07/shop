import type { Locator, Page } from '@playwright/test';
import { expect } from './test';

export const tryDemoName = 'Try the demo';

export function demoBar(page: Page): Locator {
  return page.getByRole('region', { name: 'Demo', exact: true });
}

export function headerTryDemo(page: Page): Locator {
  return page.getByRole('banner').getByRole('button', { name: tryDemoName });
}

export async function startDemoFromHeader(page: Page): Promise<void> {
  await page.goto('/');
  await headerTryDemo(page).click();
  await expect(demoBar(page)).toContainText(/^Demo: (30|29) minutes left$/);
  await expect(page.getByTestId('user-name')).toHaveText('Demo customer');
}

// Buys one unit and returns the paid order's id, with its page open.
export async function buyAndPay(page: Page, slug: string): Promise<string> {
  await page.goto(`/products/${slug}`);
  await page.getByRole('button', { name: 'Add to cart' }).click();
  await expect(page.getByText('Added to cart')).toBeVisible();
  await page.getByRole('link', { name: /^Cart/ }).click();
  await page.getByRole('button', { name: 'Checkout' }).click();
  await page.getByRole('button', { name: 'Place order' }).click();
  await expect(page).toHaveURL(/\/orders\/[0-9a-f-]{36}$/);
  const orderId = new URL(page.url()).pathname.split('/').pop() ?? '';

  await page.getByRole('button', { name: 'Pay now' }).click();
  await page.getByRole('button', { name: 'Pay', exact: true }).click();
  await expect(page).toHaveURL(new RegExp(`/orders/${orderId}$`));
  await expect(page.getByText('Paid', { exact: true })).toBeVisible({ timeout: 30_000 });
  return orderId;
}

export function emailPreview(page: Page): Locator {
  return page.getByRole('region', { name: 'Preview of the email we send' });
}
