import { cleanup, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { stubDemoShop } from '@/test/demoStubs';
import { customerMe, demoCustomerMe, ORDER_ID, orderOf } from '@/test/fixtures';
import { jsonResponse, problemResponse, urlsRequested } from '@/test/fetchStub';
import { renderApp } from '@/test/renderApp';

const orderPath = `/api/orders/${ORDER_ID}`;
const emailPath = `${orderPath}/confirmation-email`;
const demoMe = demoCustomerMe('2999-01-01T10:00:00Z');
const email = {
  from: 'orders@example.test',
  to: 'demo-1@demo.invalid',
  subject: 'Your order',
  text: 'Thank you.\n<a href="https://example.test">https://example.test</a>',
};

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

function show(status: 'PAID' | 'PENDING_PAYMENT', me = demoMe, response = jsonResponse(email)) {
  const stubs = stubDemoShop(
    {
      [orderPath]: () => jsonResponse(orderOf({ status })),
      [emailPath]: () => response,
    },
    me,
  );
  renderApp(`/orders/${ORDER_ID}`);
  return stubs;
}

describe('order email preview', () => {
  it('shows a paid demo order email as plain text', async () => {
    show('PAID');

    const preview = await screen.findByRole('region', { name: 'Preview of the email we send' });
    const body = await screen.findByText(/Thank you\./);

    expect(body.textContent).toBe(email.text);
    expect(preview.querySelector('a')).toBeNull();
    expect(preview.textContent).toContain('Fromorders@example.test');
    expect(preview.textContent).toContain('Todemo-1@demo.invalid');
    expect(preview.textContent).toContain('SubjectYour order');
  });

  it('says when the preview cannot be loaded', async () => {
    show('PAID', demoMe, problemResponse(500));

    expect((await screen.findByRole('alert')).textContent).toBe(
      'The email preview could not be loaded.',
    );
  });

  it.each([
    ['an unpaid demo order', 'PENDING_PAYMENT' as const, demoMe],
    ['a real customer', 'PAID' as const, customerMe],
  ])('is not fetched for %s', async (_case, status, me) => {
    const { fetchMock } = show(status, me);

    await screen.findByText(/Oak chair/);
    await screen.findByRole('button', { name: 'Sign out' });

    expect(screen.queryByRole('heading', { name: 'Preview of the email we send' })).toBeNull();
    expect(urlsRequested(fetchMock, emailPath)).toHaveLength(0);
  });
});
