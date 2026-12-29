import AxeBuilder from '@axe-core/playwright';
import type { Locator, Page } from '@playwright/test';
import { apiFetch, csrfTokenOf, fetchMe, sessionCookieName, signOutButton } from './support/auth';
import { sidewaysOverflow, wordmark } from './support/catalog';
import { collectBrowserDiagnostics, settle } from './support/csp';
import {
  buyAndPay,
  demoBar,
  emailPreview,
  headerTryDemo,
  startDemoFromHeader,
  tryDemoName,
} from './support/demo';
import type { BrowserDiagnostics } from './support/csp';
import { parseBody, z } from './support/json';
import { expectExactlyOneOrderMail, searchMail, orderMailPrefix } from './support/mailpit';
import { demoOrigin, expect, idpOrigin, test } from './support/test';
import { expectAccessibleAtBothWidths } from './support/widths';

// Runs in its own project against the API with demos on (see playwright.config.ts), and only in the compose stack.

const slug = 'oak-desk';
const reportDir = process.env.E2E_REPORT_DIR ?? './reports';
const desktop = { width: 1280, height: 800 };
const phone = { width: 375, height: 740 };

let diagnostics: BrowserDiagnostics;

test.beforeEach(async ({ page }) => {
  diagnostics = await collectBrowserDiagnostics(page);
});

test.afterEach(async ({ page }) => {
  await settle(page);
  expect(diagnostics.cspViolations).toEqual([]);
  expect(diagnostics.pageErrors).toEqual([]);
});

// Screenshots of the demo's own parts, kept with the report for a person to look at.
async function capture(page: Page, name: string): Promise<void> {
  const original = page.viewportSize() ?? desktop;
  for (const [label, viewport] of Object.entries({ desktop, phone })) {
    await page.setViewportSize(viewport);
    await settle(page);
    await page.screenshot({
      path: `${reportDir}/demo-screens/${name}-${label}.png`,
      fullPage: true,
    });
  }
  await page.setViewportSize(original);
}

test('signed out, the shop offers the demo except in the admin area', async ({ page }) => {
  await page.goto(`/products/${slug}`);
  await expect(headerTryDemo(page)).toBeVisible();
  await expect(page.getByRole('main').getByRole('button', { name: tryDemoName })).toBeVisible();
  await expect(page.getByRole('link', { name: /^Sign in/ })).toHaveCount(0);

  await page.goto('/cart');
  await expect(page.getByRole('heading', { level: 1, name: 'Start a demo' })).toBeVisible();
  await expect(page.getByRole('main').getByRole('button', { name: tryDemoName })).toBeVisible();
  await expectAccessibleAtBothWidths(page, 'the demo prompt on the cart page');

  await page.goto('/admin');
  await expect(page.getByRole('heading', { level: 1, name: 'Sign in' })).toBeVisible();
  await expect(page.getByRole('main').getByRole('link', { name: 'Sign in' })).toBeVisible();
  await expect(page.getByRole('button', { name: tryDemoName })).toHaveCount(0);
});

test('a visitor starts a demo, buys, pays, reads the email preview and signs out', async ({
  page,
}) => {
  test.setTimeout(90_000);
  const toIdentityProvider: Array<string> = [];
  page.on('request', (request) => {
    if (request.url().startsWith(idpOrigin)) {
      toIdentityProvider.push(request.url());
    }
  });

  await startDemoFromHeader(page);
  await expect(demoBar(page)).toBeFocused();
  const me = await fetchMe(page);
  expect(me.roles).toEqual(['customer']);
  expect(me.email).toMatch(/^demo-[0-9a-f-]{36}@demo\.invalid$/);
  await expectAccessibleAtBothWidths(page, 'the demo bar');
  await capture(page, 'demo-bar');

  const orderId = await buyAndPay(page, slug);
  const preview = emailPreview(page);
  await expect(preview.getByRole('definition')).toHaveText([
    /@shop\.test/,
    me.email ?? '',
    new RegExp(orderMailPrefix(orderId)),
  ]);
  await expect(preview).toContainText(orderId);
  await expectAccessibleAtBothWidths(page, 'the paid order with the email preview');
  await capture(page, 'email-preview');

  await expectExactlyOneOrderMail(orderId, me.email ?? '');
  const [mail] = await searchMail(orderMailPrefix(orderId));
  const shown = await preview.locator('p').last().textContent();
  expect(mail?.text.replaceAll('\r\n', '\n').trim()).toBe(shown?.trim());

  await signOutButton(page).click();
  await expect(page).toHaveURL(`${demoOrigin}/`);
  await expect(headerTryDemo(page)).toBeVisible();
  await expect(demoBar(page)).toHaveCount(0);
  expect((await fetchMe(page)).authenticated).toBe(false);
  expect(toIdentityProvider).toEqual([]);
});

test('a demo is refused by the admin area and cannot start a second one', async ({ page }) => {
  await startDemoFromHeader(page);
  const { subject } = await fetchMe(page);

  expect((await apiFetch(page, '/api/admin/products')).status).toBe(403);
  for (const path of ['/api/admin/products', '/api/demo/session']) {
    const csrfToken = await csrfTokenOf(page);
    const response = await apiFetch(page, path, { method: 'POST', csrfToken, json: {} });
    expect(response.status, path).toBe(403);
  }
  expect((await fetchMe(page)).subject).toBe(subject);

  await page.goto('/admin');
  await expect(
    page.getByRole('heading', { level: 1, name: 'You do not have access' }),
  ).toBeVisible();
  await expect(page.getByRole('table')).toHaveCount(0);
});

test('a demo whose session is gone is shown as ended and can be replaced', async ({ page }) => {
  await page.clock.install();
  await startDemoFromHeader(page);
  const first = (await fetchMe(page)).subject;

  await page.context().clearCookies({ name: sessionCookieName });
  await page.clock.fastForward('31:00');

  await expect(demoBar(page).getByRole('status')).toHaveText('Your demo has ended');
  const restart = demoBar(page).getByRole('button', { name: 'Start a new demo' });
  await expect(restart).toBeVisible();
  await expectAccessibleAtBothWidths(page, 'the ended demo');
  await capture(page, 'demo-ended');

  await restart.click();
  await expect(page.getByTestId('user-name')).toHaveText('Demo customer');
  await expect(demoBar(page).getByRole('status')).toBeEmpty();
  expect((await fetchMe(page)).subject).not.toBe(first);
});

async function refuseDemos(page: Page, type: string, retryAfterSeconds: number): Promise<void> {
  await page.route('**/api/demo/session', (route) =>
    route.fulfill({
      status: 429,
      contentType: 'application/problem+json',
      headers: { 'Retry-After': String(retryAfterSeconds) },
      body: JSON.stringify({ type: `tag:shop.dev,2026:${type}`, status: 429 }),
    }),
  );
}

interface Box {
  x: number;
  y: number;
  width: number;
  height: number;
}

async function boxOf(locator: Locator): Promise<Box> {
  const box = await locator.boundingBox();
  expect(box).not.toBeNull();
  return box ?? { x: 0, y: 0, width: 0, height: 0 };
}

const overlap = (a: Box, b: Box) =>
  a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height;

const busy = 'All demos are in use. Try again in about 25 minutes.';
const limited = 'You have started several demos from this connection. Try again in about 1 minute.';

// The limits are set in the server and tested there; here the answer is staged and the message is what counts.
// The viewport is set before the click: crossing the phone breakpoint remounts the button and drops its message.
for (const width of [320, 375, 1280]) {
  test(`a refused start explains itself in the header at ${width}px`, async ({ page }) => {
    await page.setViewportSize({ width, height: 740 });
    await refuseDemos(page, 'demo-busy', 1500);
    await page.goto('/');
    await headerTryDemo(page).click();

    const alert = page.getByRole('banner').getByRole('alert');
    await expect(alert).toHaveText(busy);
    await expect(headerTryDemo(page)).toHaveAttribute('aria-disabled', 'false');
    await settle(page);
    await page.screenshot({ path: `${reportDir}/demo-screens/refused-header-${width}px.png` });

    expect(await sidewaysOverflow(page)).toBeLessThanOrEqual(0);
    const alertBox = await boxOf(alert);
    expect(alertBox.x).toBeGreaterThanOrEqual(0);
    expect(alertBox.x + alertBox.width).toBeLessThanOrEqual(width);
    expect(overlap(alertBox, await boxOf(wordmark(page)))).toBe(false);
    expect(overlap(alertBox, await boxOf(page.getByRole('search')))).toBe(false);
    const accessibility = await new AxeBuilder({ page })
      .withTags(['wcag2a', 'wcag2aa', 'wcag21aa', 'wcag22aa'])
      .analyze();
    expect(accessibility.violations).toEqual([]);
  });

  test(`a refused start explains itself on the cart page at ${width}px`, async ({ page }) => {
    await page.setViewportSize({ width, height: 740 });
    await refuseDemos(page, 'demo-limit', 20);
    await page.goto('/cart');
    await page.getByRole('main').getByRole('button', { name: tryDemoName }).click();

    await expect(page.getByRole('main').getByRole('alert')).toHaveText(limited);
    await settle(page);
    await page.screenshot({ path: `${reportDir}/demo-screens/refused-prompt-${width}px.png` });
    expect(await sidewaysOverflow(page)).toBeLessThanOrEqual(0);
    const accessibility = await new AxeBuilder({ page })
      .withTags(['wcag2a', 'wcag2aa', 'wcag21aa', 'wcag22aa'])
      .analyze();
    expect(accessibility.violations).toEqual([]);
  });
}

test('the server answers a demo start with the end of the demo', async ({ page }) => {
  await page.goto('/');
  await expect(headerTryDemo(page)).toBeVisible();
  const response = page.waitForResponse('**/api/demo/session');
  await headerTryDemo(page).click();

  const started = await response;
  expect(started.status()).toBe(201);
  expect(started.headers()['cache-control']).toBe('no-store');
  const { endsAt } = parseBody(z.object({ endsAt: z.string() }), await started.text());
  const minutesLeft = (Date.parse(endsAt) - Date.now()) / 60_000;
  expect(minutesLeft).toBeGreaterThan(29);
  expect(minutesLeft).toBeLessThanOrEqual(30.1);
});
