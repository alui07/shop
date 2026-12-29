import { expect, test } from '@playwright/test';
import type { BrowserContext, Page } from '@playwright/test';
import { e2eDescription, findAdminProductBySlug } from '../specs/support/admin';
import { apiFetch, csrfCookieName, fetchMe, signOutButton } from '../specs/support/auth';
import { parseBody, z } from '../specs/support/json';
import { expectExactlyOneOrderMail } from '../specs/support/mailpit';
import { stockedUnitPriceMinor, uniqueWombat } from '../specs/support/stockedProduct';
import { forwarded, idpOrigin, origin, ownerEmail, ownerPassword, publicHost } from './env';
import { send } from './raw';
import assert from 'node:assert';

// The owner's side, through the tunnel's addresses. The order buys a product made for it, so the seeded
// stock that stock.sh counts stays untouched. The sign-in helpers in specs/support are bound to localhost.

test.describe.configure({ mode: 'serial' });

const product = uniqueWombat();
let productCreated = false;
let context: BrowserContext;
let owner: Page;

async function csrfToken(page: Page): Promise<string> {
  const cookies = await page.context().cookies(origin);
  const token = cookies.find((cookie) => cookie.name === csrfCookieName)?.value;
  assert.ok(token, `${csrfCookieName} cookie`);
  return token;
}

// Signed out, the header offers the demo, so the owner signs in through the admin area's prompt.
async function openSignIn(page: Page): Promise<void> {
  await page.goto('/admin');
  await page.getByRole('main').getByRole('link', { name: 'Sign in' }).click();
  await expect(page).toHaveURL(new RegExp(`^${idpOrigin}/realms/shop/`));
}

async function signInAsOwner(page: Page): Promise<void> {
  await openSignIn(page);
  await page.getByLabel(/email/i).fill(ownerEmail);
  // fill() would record the password in step titles, error logs and the HTML report; an evaluate argument
  // is not recorded. Submitting in the same call leaves no filled form for a failure snapshot.
  await page.getByLabel('Password', { exact: true }).evaluate((input, password) => {
    Reflect.set(input, 'value', password);
    input.closest('form')?.requestSubmit();
  }, ownerPassword());
  await expect(signOutButton(page)).toBeVisible();
  expect(new URL(page.url()).origin).toBe(origin);
}

// Cancels orders awaiting payment and empties the cart, which an earlier failed run may have left.
async function resetCart(page: Page): Promise<void> {
  const token = await csrfToken(page);
  const cart = await apiFetch(page, '/api/cart');
  expect(cart.status).toBe(200);
  const { lines } = parseBody(
    z.object({ lines: z.array(z.object({ productSlug: z.string() })) }),
    cart.body,
  );
  for (const { productSlug } of lines) {
    const removed = await apiFetch(page, `/api/cart/lines/${productSlug}`, {
      method: 'DELETE',
      csrfToken: token,
    });
    expect(removed.status).toBe(200);
  }
  const orders = await apiFetch(page, '/api/orders?size=50');
  expect(orders.status).toBe(200);
  const { items } = parseBody(
    z.object({ items: z.array(z.object({ id: z.string(), status: z.string() })) }),
    orders.body,
  );
  for (const order of items.filter((item) => item.status === 'PENDING_PAYMENT')) {
    const cancelled = await apiFetch(page, `/api/orders/${order.id}/cancel`, {
      method: 'POST',
      csrfToken: token,
    });
    expect([200, 409]).toContain(cancelled.status);
  }
}

async function createProduct(page: Page): Promise<void> {
  const token = await csrfToken(page);
  const created = await apiFetch(page, '/api/admin/products', {
    method: 'POST',
    csrfToken: token,
    json: {
      slug: product.slug,
      name: product.name,
      description: e2eDescription,
      priceMinor: stockedUnitPriceMinor,
      categorySlug: 'garden',
      active: true,
    },
  });
  expect(created.status, created.body).toBe(201);
  productCreated = true;
  const { id, stock } = parseBody(
    z.object({ id: z.number(), stock: z.object({ version: z.number() }) }),
    created.body,
  );
  const stocked = await apiFetch(page, `/api/admin/products/${id}/stock`, {
    method: 'PUT',
    csrfToken: token,
    json: { onHand: 2, version: stock.version },
  });
  expect(stocked.status, stocked.body).toBe(200);
}

async function deactivateProduct(page: Page): Promise<void> {
  const { id } = await findAdminProductBySlug(page, product.slug);
  const detail = await apiFetch(page, `/api/admin/products/${id}`);
  expect(detail.status).toBe(200);
  const current = parseBody(z.object({ version: z.number() }), detail.body);
  const response = await apiFetch(page, `/api/admin/products/${id}`, {
    method: 'PUT',
    csrfToken: await csrfToken(page),
    json: {
      name: product.name,
      description: e2eDescription,
      priceMinor: stockedUnitPriceMinor,
      categorySlug: 'garden',
      active: false,
      version: current.version,
    },
  });
  expect(response.status, response.body).toBe(200);
}

test.beforeAll(async ({ browser }) => {
  context = await browser.newContext();
  owner = await context.newPage();
  await signInAsOwner(owner);
  await resetCart(owner);
});

test.afterAll(async () => {
  if (productCreated) {
    await deactivateProduct(owner);
  }
  await context?.close();
});

test('the owner signs in as admin and customer and opens the admin pages', async () => {
  const me = await fetchMe(owner);
  expect(me.email).toBe(ownerEmail);
  expect(me.roles).toEqual(expect.arrayContaining(['admin', 'customer']));

  await owner.goto('/admin');
  await expect(owner.getByRole('heading', { level: 1, name: 'Admin products' })).toBeVisible();
  await expect(owner.getByRole('table')).toBeVisible();
});

test('the owner places and pays for an order and the confirmation reaches Mailpit', async () => {
  await createProduct(owner);
  await owner.goto(`/products/${product.slug}`);
  await owner.getByRole('button', { name: 'Add to cart' }).click();
  await expect(owner.getByText('Added to cart')).toBeVisible();
  await owner.getByRole('link', { name: /^Cart/ }).click();
  await owner.getByRole('button', { name: 'Checkout' }).click();
  await owner.getByRole('button', { name: 'Place order' }).click();
  await expect(owner).toHaveURL(/\/orders\/[0-9a-f-]{36}$/);
  const orderId = new URL(owner.url()).pathname.split('/').pop() ?? '';

  await owner.getByRole('button', { name: 'Pay now' }).click();
  await owner.getByRole('button', { name: 'Pay', exact: true }).click();
  await expect(owner).toHaveURL(new RegExp(`/orders/${orderId}$`));
  await expect(owner.getByText('Paid', { exact: true })).toBeVisible({ timeout: 30_000 });

  await expectExactlyOneOrderMail(orderId, ownerEmail);
});

test('registration is closed on the private side', async ({ page }) => {
  await openSignIn(page);
  await expect(page.getByLabel('Password', { exact: true })).toBeVisible();
  await expect(page.getByRole('link', { name: 'Register' })).toHaveCount(0);

  // The registration form's address, with the sign-in request's own parameters.
  const response = await page.goto(
    page.url().replace('/openid-connect/auth', '/openid-connect/registrations'),
  );
  expect(response?.status()).toBe(400);
  await expect(page.getByText('Registration not allowed')).toBeVisible();
});

test('Argo CD answers through the tunnel', async () => {
  const response = await fetch(forwarded.argocd);
  expect(response.status).toBe(200);
});

const onIdp = (path: string) =>
  send({ secure: true, ...forwarded.idp, host: `${publicHost}:8089`, path });

test('the private identity listener has no admin console', async () => {
  expect((await onIdp('/realms/shop/.well-known/openid-configuration')).status).toBe(200);
  for (const path of ['/admin/', '/realms/master']) {
    expect((await onIdp(path)).status, path).toBe(404);
  }
});
