import { cartOf, customerMe, ORDER_ID } from '@/test/fixtures';
import { jsonResponse, stubFetch } from '@/test/fetchStub';
import type { Responder } from '@/test/fetchStub';

export const orderPath = `/api/orders/${ORDER_ID}`;
export const pspPath = '/api/fake-psp/payments/tok_1';

export function stubShop(responders: Record<string, Responder>, me: unknown = customerMe) {
  return stubFetch({
    '/api/me': () => jsonResponse(me),
    '/api/cart': () => jsonResponse(cartOf([], 0)),
    ...responders,
  });
}

export const pspPayment = {
  amountMinor: 10_000,
  currency: 'EUR',
  expiresAt: '2999-01-01T10:20:00Z',
  merchantReference: '22222222-2222-4222-8222-222222222222',
  returnUrl: `/orders/${ORDER_ID}`,
  status: 'PENDING',
};
