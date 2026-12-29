import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Link, useNavigate } from '@tanstack/react-router';
import { useCallback, useId, useState } from 'react';
import { cartQuery } from '@/api/cart';
import { orderQuery } from '@/api/orders';
import type { components } from '@/api/schema';
import { Button } from '@/components/ui/button';
import { useDocumentTitle } from '@/hooks/useDocumentTitle';
import { failureMessage } from '@/lib/failureMessage';
import { formatPrice } from '@/lib/price';
import { placeOrder } from '@/lib/placeOrder';
import type { PlaceOrderResult } from '@/lib/placeOrder';
import { customerGate } from './customerGate';
import { EmptyState } from './EmptyState';
import { ErrorAlert } from './ErrorAlert';
import { LineItem } from './LineItem';
import { LoadingMessage } from './LoadingMessage';
import { SummaryLayout, SummaryPanel } from './SummaryPanel';

type Cart = components['schemas']['Cart'];

const CART_CHANGED_MESSAGE = 'Your cart changed. Check it and try again.';
const RESERVATION_LIMIT_MESSAGE =
  "You can't reserve more of this product until your unpaid orders are paid or cancelled.";
const TOO_MANY_PENDING_MESSAGE = 'You have too many orders awaiting payment.';
const ORDER_LIMIT_MESSAGE = 'You have reached the order limit for this demo.';
const OUT_OF_STOCK_MESSAGE = 'Not enough stock for the products below.';
const PLACE_FAILED_MESSAGE = 'The order could not be placed. Try again.';

interface Problems {
  alert: string;
  productNames: Array<string>;
}

function problemsOf(result: Exclude<PlaceOrderResult, { kind: 'placed' }>, cart: Cart): Problems {
  const namesOf = (slugs: Array<string>) =>
    slugs.map((slug) => cart.lines.find((line) => line.productSlug === slug)?.name ?? slug);
  switch (result.kind) {
    case 'cart-changed':
      return { alert: CART_CHANGED_MESSAGE, productNames: [] };
    case 'too-many-pending-orders':
      return { alert: TOO_MANY_PENDING_MESSAGE, productNames: [] };
    case 'order-limit':
      return { alert: ORDER_LIMIT_MESSAGE, productNames: [] };
    case 'out-of-stock':
      return { alert: OUT_OF_STOCK_MESSAGE, productNames: namesOf(result.slugs) };
    case 'reservation-limit':
      return { alert: RESERVATION_LIMIT_MESSAGE, productNames: namesOf(result.slugs) };
    case 'failed':
      return {
        alert: failureMessage(result.error, PLACE_FAILED_MESSAGE),
        productNames: [],
      };
  }
}

export function CheckoutView() {
  useDocumentTitle('Checkout');
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const { data: cart, error, isPending } = useQuery(cartQuery);
  const [placing, setPlacing] = useState(false);
  const [problems, setProblems] = useState<Problems>();
  const blockedReasonId = useId();

  const focusWhenShown = useCallback((element: HTMLDivElement | null) => element?.focus(), []);

  const gate = customerGate(error);
  if (gate) {
    return gate;
  }

  const handlePlace = async (current: Cart) => {
    setPlacing(true);
    setProblems(undefined);
    const result = await placeOrder(current);
    if (result.kind === 'placed') {
      queryClient.setQueryData(orderQuery(result.order.id).queryKey, result.order);
      void queryClient.invalidateQueries({ queryKey: ['orders'] });
      void queryClient.invalidateQueries({ queryKey: cartQuery.queryKey });
      await navigate({ to: '/orders/$id', params: { id: result.order.id } });
      return;
    }
    setProblems(problemsOf(result, current));
    if (result.kind !== 'failed') {
      void queryClient.invalidateQueries({ queryKey: cartQuery.queryKey });
    }
    setPlacing(false);
  };

  const hasLines = cart !== undefined && cart.lines.length > 0;
  const isEmpty = cart !== undefined && !hasLines;
  const hasUnavailableLine = cart?.lines.some((line) => !line.available) ?? false;

  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-[650]">Checkout</h1>
      {isPending && <LoadingMessage text="Loading cart" />}
      {error && <ErrorAlert>The cart could not be loaded.</ErrorAlert>}
      {problems && (
        <ErrorAlert tabIndex={-1} ref={focusWhenShown} className="space-y-2">
          <p>{problems.alert}</p>
          {problems.productNames.length > 0 && (
            <ul className="list-disc pl-5">
              {problems.productNames.map((name) => (
                <li key={name}>{name}</li>
              ))}
            </ul>
          )}
        </ErrorAlert>
      )}
      {isEmpty && !placing && <EmptyState message="Your cart is empty" />}
      {isEmpty && placing && <LoadingMessage text="Placing order" />}
      {hasLines && (
        <SummaryLayout>
          <div className="space-y-4">
            <ul>
              {cart.lines.map((line) => (
                <LineItem
                  key={line.productSlug}
                  slug={line.productSlug}
                  details={
                    <>
                      <p className="font-medium">
                        {line.name} × {line.quantity}
                      </p>
                      {!line.available && (
                        <p className="text-sm text-destructive">Not available in this quantity</p>
                      )}
                    </>
                  }
                  amounts={
                    <p className="font-medium whitespace-nowrap">{formatPrice(line.lineTotal)}</p>
                  }
                />
              ))}
            </ul>
            <Link to="/cart" className="inline-flex min-h-6 items-center underline">
              Edit cart
            </Link>
          </div>
          <SummaryPanel>
            <p className="text-xl font-semibold tabular-nums">Total {formatPrice(cart.total)}</p>
            <p className="text-sm">You pay after placing the order.</p>
            <div role="status" id={blockedReasonId} className="text-sm">
              {hasUnavailableLine && (
                <p>Some products are not available in this quantity. Check your cart.</p>
              )}
            </div>
            <Button
              className="h-12 w-full text-base"
              disabled={placing || hasUnavailableLine}
              aria-describedby={blockedReasonId}
              onClick={() => void handlePlace(cart)}
            >
              Place order
            </Button>
          </SummaryPanel>
        </SummaryLayout>
      )}
    </div>
  );
}
