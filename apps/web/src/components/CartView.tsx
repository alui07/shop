import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Link, useNavigate } from '@tanstack/react-router';
import { useId, useRef } from 'react';
import { cartQuery, putCartLine, removeCartLine } from '@/api/cart';
import { toProblemError } from '@/api/problemError';
import type { components } from '@/api/schema';
import { Button } from '@/components/ui/button';
import { useDocumentTitle } from '@/hooks/useDocumentTitle';
import { failureMessage } from '@/lib/failureMessage';
import { formatPrice } from '@/lib/price';
import { customerGate } from './customerGate';
import { EmptyState } from './EmptyState';
import { ErrorAlert } from './ErrorAlert';
import { LabeledSelect } from './LabeledSelect';
import { LineItem } from './LineItem';
import { LoadingMessage } from './LoadingMessage';
import { SummaryLayout, SummaryPanel } from './SummaryPanel';

type CartLine = components['schemas']['CartLine'];

const MAX_QUANTITY = 10;
const QUANTITY_OPTIONS = Array.from({ length: MAX_QUANTITY }, (_, index) => ({
  value: String(index + 1),
  label: String(index + 1),
}));

function CartLineRow({
  line,
  busy,
  onQuantity,
  onRemove,
}: {
  line: CartLine;
  busy: boolean;
  onQuantity: (quantity: number) => void;
  onRemove: () => void;
}) {
  return (
    <LineItem
      slug={line.productSlug}
      hasControls
      details={
        <>
          <p className="font-medium">
            {line.available ? (
              <Link
                to="/products/$slug"
                params={{ slug: line.productSlug }}
                className="underline-offset-4 hover:underline"
              >
                {line.name}
              </Link>
            ) : (
              line.name
            )}
          </p>
          <p className="text-sm whitespace-nowrap text-muted-foreground tabular-nums">
            {formatPrice(line.unitPrice)} each
          </p>
          {!line.available && (
            <p className="text-sm text-destructive">Not available in this quantity</p>
          )}
        </>
      }
      amounts={
        <div className="flex flex-wrap items-end gap-3 @xl:justify-end">
          <LabeledSelect
            label="Quantity"
            hiddenSuffix={`of ${line.name}`}
            value={String(line.quantity)}
            options={QUANTITY_OPTIONS}
            busy={busy}
            onChange={(value) => onQuantity(Number(value))}
          />
          <p className="ml-auto flex h-10 min-w-24 items-center justify-end font-medium whitespace-nowrap">
            {formatPrice(line.lineTotal)}
          </p>
          <Button
            variant="outline"
            aria-label={`Remove ${line.name}`}
            aria-disabled={busy}
            className="h-10 aria-disabled:pointer-events-none aria-disabled:opacity-50"
            onClick={onRemove}
          >
            Remove
          </Button>
        </div>
      }
    />
  );
}

export function CartView() {
  useDocumentTitle('Cart');
  const queryClient = useQueryClient();
  const navigate = useNavigate();
  const { data: cart, error, isPending } = useQuery(cartQuery);
  const headingRef = useRef<HTMLHeadingElement>(null);
  const blockedReasonId = useId();

  const change = useMutation({
    mutationFn: ({ slug, quantity }: { slug: string; quantity: number | null }) =>
      quantity === null ? removeCartLine(slug) : putCartLine(slug, quantity),
    onSuccess: (updated) => queryClient.setQueryData(cartQuery.queryKey, updated),
    onError: () => void queryClient.invalidateQueries({ queryKey: cartQuery.queryKey }),
  });

  const gate = customerGate(error);
  if (gate) {
    return gate;
  }

  const hasLines = cart !== undefined && cart.lines.length > 0;
  const hasUnavailableLine = cart?.lines.some((line) => !line.available) ?? false;

  return (
    <div className="space-y-6">
      <h1 ref={headingRef} tabIndex={-1} className="text-2xl font-[650]">
        Cart
      </h1>
      {isPending && <LoadingMessage text="Loading cart" />}
      {error && <ErrorAlert>The cart could not be loaded.</ErrorAlert>}
      {change.error && (
        <ErrorAlert>
          {failureMessage(
            toProblemError(change.error),
            'The cart could not be changed. Try again.',
          )}
        </ErrorAlert>
      )}
      {cart && !hasLines && <EmptyState message="Your cart is empty" />}
      {hasLines && (
        <SummaryLayout>
          <ul>
            {cart.lines.map((line) => (
              <CartLineRow
                key={line.productSlug}
                line={line}
                busy={change.isPending}
                onQuantity={(quantity) => {
                  if (!change.isPending) {
                    change.mutate({ slug: line.productSlug, quantity });
                  }
                }}
                onRemove={() => {
                  if (!change.isPending) {
                    change.mutate(
                      { slug: line.productSlug, quantity: null },
                      { onSuccess: () => headingRef.current?.focus() },
                    );
                  }
                }}
              />
            ))}
          </ul>
          <SummaryPanel>
            <p className="text-xl font-semibold tabular-nums">Total {formatPrice(cart.total)}</p>
            <div role="status" id={blockedReasonId} className="text-sm">
              {hasUnavailableLine && <p>Change or remove the unavailable products to check out.</p>}
            </div>
            <Button
              className="h-12 w-full text-base"
              disabled={hasUnavailableLine}
              aria-describedby={blockedReasonId}
              onClick={() => void navigate({ to: '/checkout' })}
            >
              Checkout
            </Button>
          </SummaryPanel>
        </SummaryLayout>
      )}
    </div>
  );
}
