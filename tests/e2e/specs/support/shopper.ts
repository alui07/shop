import type { Page } from '@playwright/test';
import { apiFetch, csrfTokenOf } from './auth';
import type { Role } from './auth';
import { expect } from './test';
import { parseBody, z } from './json';

const cartBodySchema = z.object({ lines: z.array(z.object({ productSlug: z.string() })) });

const orderPageBodySchema = z.object({
  items: z.array(z.object({ id: z.string(), status: z.string() })),
  totalPages: z.number(),
});

// Leaves the signed-in shopper with an empty cart and no order awaiting payment, so specs that
// buy never see stock or the pending-order cap held by an earlier run. The page must be signed in.
export async function resetShopper(page: Page, role: Role): Promise<void> {
  const csrfToken = await csrfTokenOf(page);

  const cart = await apiFetch(page, '/api/cart');
  expect(cart.status, `${role} cart`).toBe(200);
  for (const line of parseBody(cartBodySchema, cart.body).lines) {
    const removed = await apiFetch(page, `/api/cart/lines/${line.productSlug}`, {
      method: 'DELETE',
      csrfToken,
    });
    expect(removed.status, `${role} remove ${line.productSlug}`).toBe(200);
  }

  for (const orderId of await pendingOrderIds(page)) {
    const cancelled = await apiFetch(page, `/api/orders/${orderId}/cancel`, {
      method: 'POST',
      csrfToken,
    });
    // 409: the hold ran out meanwhile and the order is already expired.
    expect([200, 409], `${role} cancel ${orderId}`).toContain(cancelled.status);
  }
}

async function pendingOrderIds(page: Page): Promise<Array<string>> {
  const ids: Array<string> = [];
  for (let pageNumber = 0; ; pageNumber += 1) {
    const response = await apiFetch(page, `/api/orders?size=50&page=${pageNumber}`);
    expect(response.status).toBe(200);
    const body = parseBody(orderPageBodySchema, response.body);
    ids.push(...body.items.filter((o) => o.status === 'PENDING_PAYMENT').map((o) => o.id));
    if (pageNumber + 1 >= body.totalPages) {
      return ids;
    }
  }
}
