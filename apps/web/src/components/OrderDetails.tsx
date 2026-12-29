import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import type { ReactNode } from 'react';
import { cancelOrder, orderQuery } from '@/api/orders';
import { toProblemError } from '@/api/problemError';
import { meQuery } from '@/api/session';
import type { components } from '@/api/schema';
import { Button } from '@/components/ui/button';
import { useHasPassed } from '@/hooks/useHasPassed';
import { formatDateTime } from '@/lib/dateTime';
import { failureMessage } from '@/lib/failureMessage';
import { effectiveStatus, PAYMENT_STATUS_LABELS } from '@/lib/orderStatus';
import { formatPrice } from '@/lib/price';
import { ErrorAlert } from './ErrorAlert';
import { LineItem } from './LineItem';
import { OrderEmailPreview } from './OrderEmailPreview';
import { PayNowButton } from './PayNowButton';
import { StatusBadge } from './StatusBadge';
import { SummaryLayout, SummaryPanel } from './SummaryPanel';

type Order = components['schemas']['Order'];

const CANCEL_REFUSED_MESSAGE = 'This order can no longer be cancelled.';

export function OrderDetails({
  order,
  confirming,
  alert,
}: {
  order: Order;
  confirming: boolean;
  alert: ReactNode;
}) {
  const queryClient = useQueryClient();
  const { data: me } = useQuery(meQuery);
  const holdEnded = useHasPassed(order.expiresAt);
  const status = effectiveStatus(order.status, holdEnded);
  const awaitingPayment = status === 'PENDING_PAYMENT' && !confirming;

  const cancel = useMutation({
    mutationFn: () => cancelOrder(order.id),
    onSuccess: (cancelled) => {
      queryClient.setQueryData(orderQuery(order.id).queryKey, cancelled);
      void queryClient.invalidateQueries({ queryKey: ['orders'] });
    },
    onError: () => void queryClient.invalidateQueries({ queryKey: orderQuery(order.id).queryKey }),
  });
  const cancelError = cancel.error === null ? null : toProblemError(cancel.error);

  return (
    <div className="space-y-6">
      <div className="space-y-2">
        <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
          <h1 className="text-2xl font-[650]">Order</h1>
          {confirming ? (
            <p role="status">Payment is being confirmed.</p>
          ) : (
            <StatusBadge status={status} />
          )}
        </div>
        <div className="text-sm text-muted-foreground">
          <p>
            Placed <time dateTime={order.createdAt}>{formatDateTime(order.createdAt)}</time>
          </p>
          {order.paymentStatus && <p>Payment: {PAYMENT_STATUS_LABELS[order.paymentStatus]}</p>}
          {order.latePayment && <p>Paid after the reservation ended</p>}
        </div>
      </div>
      {alert}
      <SummaryLayout>
        <SummaryPanel className="lg:col-start-2 lg:row-start-1">
          {awaitingPayment && (
            <p className="rounded-md border border-warning bg-warning-surface p-3 font-medium text-warning">
              Reserved until{' '}
              <time dateTime={order.expiresAt}>{formatDateTime(order.expiresAt)}</time>
            </p>
          )}
          <p className="text-xl font-semibold tabular-nums">Total {formatPrice(order.total)}</p>
          {cancel.isSuccess && <p role="status">Order cancelled</p>}
          {cancelError && (
            <ErrorAlert className="bg-background">
              {cancelError.status === 409
                ? CANCEL_REFUSED_MESSAGE
                : failureMessage(cancelError, 'The order could not be cancelled. Try again.')}
            </ErrorAlert>
          )}
          {awaitingPayment && (
            <div className="flex flex-col gap-3">
              <PayNowButton orderId={order.id} />
              <Button
                variant="outline"
                className="h-12 w-full text-base"
                disabled={cancel.isPending}
                onClick={() => cancel.mutate()}
              >
                Cancel order
              </Button>
            </div>
          )}
        </SummaryPanel>
        <ul className="lg:col-start-1 lg:row-start-1">
          {order.lines.map((line) => (
            <LineItem
              key={line.productSlug}
              slug={line.productSlug}
              details={
                <p className="font-medium">
                  {line.name} × {line.quantity}
                </p>
              }
              amounts={
                <>
                  <p className="font-medium whitespace-nowrap">{formatPrice(line.lineTotal)}</p>
                  <p className="text-sm whitespace-nowrap text-muted-foreground">
                    {formatPrice(line.unitPrice)} each
                  </p>
                </>
              }
            />
          ))}
        </ul>
      </SummaryLayout>
      {order.status === 'PAID' && me?.demoEndsAt && <OrderEmailPreview orderId={order.id} />}
    </div>
  );
}
