// Customer buys one Copper Kettle: add to cart, checkout, pay on the fake provider page,
// see Paid, and receive the confirmation mail. verify.sh run also dumps the latest orders rows.
const { expect, journey, note, shot, signIn, apiGet, saveJson, waitForMail } = require('/drive/lib.cjs');

journey('checkout-pay', async ({ page }) => {
  const email = await signIn(page, 'customer');

  await page.goto('/products/copper-kettle');
  await expect(page.getByRole('heading', { level: 1, name: 'Copper Kettle' })).toBeVisible();
  await page.getByLabel('Quantity').selectOption('1');
  await page.getByRole('button', { name: 'Add to cart' }).click();
  await expect(page.getByText('Added to cart')).toBeVisible();
  await shot(page, 'added-to-cart');

  await page.getByRole('link', { name: /^Cart/ }).click();
  await expect(page.getByRole('heading', { level: 1, name: 'Cart' })).toBeVisible();
  await shot(page, 'cart');
  await page.getByRole('button', { name: 'Checkout' }).click();
  await expect(page.getByRole('heading', { level: 1, name: 'Checkout' })).toBeVisible();
  await shot(page, 'checkout');
  await page.getByRole('button', { name: 'Place order' }).click();
  await expect(page).toHaveURL(/\/orders\/[0-9a-f-]{36}$/);
  const orderId = page.url().split('/').pop();
  await expect(page.getByText('Awaiting payment', { exact: true })).toBeVisible();
  await shot(page, 'order-awaiting-payment');
  note(`order ${orderId} placed`);

  await page.getByRole('button', { name: 'Pay now' }).click();
  await expect(page).toHaveURL(/\/fake-psp\/[^/]+$/);
  await expect(page.getByRole('heading', { level: 1, name: 'Fake payment provider' })).toBeVisible();
  await shot(page, 'fake-psp');
  await page.getByRole('button', { name: 'Pay', exact: true }).click();

  await expect(page).toHaveURL(new RegExp(`/orders/${orderId}$`));
  await expect(page.getByText('Paid', { exact: true })).toBeVisible({ timeout: 30_000 });
  await page.reload();
  await expect(page.getByText('Paid', { exact: true })).toBeVisible();
  await shot(page, 'order-paid-after-reload');

  const order = await apiGet(page, `/api/orders/${orderId}`);
  saveJson('api-order', order);
  expect(order.body.status).toBe('PAID');

  const mails = await waitForMail(`${orderId.slice(0, 8)} to:${email}`);
  saveJson('mailpit-confirmation', mails.map((m) => ({ subject: m.Subject, to: m.To, created: m.Created })));
  expect(mails).toHaveLength(1);
  note(`order ${orderId} PAID, one confirmation mail to ${email}`);
});
