import { useQuery } from '@tanstack/react-query';
import { Link } from '@tanstack/react-router';
import { ordersQuery } from '@/api/orders';
import { useDocumentTitle } from '@/hooks/useDocumentTitle';
import { formatDateTime } from '@/lib/dateTime';
import { formatPrice } from '@/lib/price';
import { customerGate } from './customerGate';
import { EmptyState } from './EmptyState';
import { ErrorAlert } from './ErrorAlert';
import { LoadingMessage } from './LoadingMessage';
import { Pagination } from './Pagination';
import { StatusBadge } from './StatusBadge';

export function OrdersView({ page }: { page: number | undefined }) {
  useDocumentTitle('Your orders');
  const { data, error, isPending } = useQuery(ordersQuery(page));

  const gate = customerGate(error);
  if (gate) {
    return gate;
  }

  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-[650]">Your orders</h1>
      {isPending && <LoadingMessage text="Loading orders" />}
      {error && <ErrorAlert>Your orders could not be loaded.</ErrorAlert>}
      {data && data.totalItems === 0 && <EmptyState message="You have no orders yet" />}
      {data && data.totalItems > 0 && (
        <div className="max-w-3xl space-y-6">
          <ul role="list" aria-label="Your orders, newest first" className="border-t">
            {data.items.map((order) => (
              <li
                key={order.id}
                className="relative flex flex-wrap items-center justify-between gap-x-6 gap-y-2 border-b py-4"
              >
                <Link
                  to="/orders/$id"
                  params={{ id: order.id }}
                  className="min-w-0 font-medium wrap-anywhere underline after:absolute after:-inset-x-2 after:inset-y-0 after:rounded-md focus-visible:outline-none focus-visible:after:outline-2 focus-visible:after:-outline-offset-2 focus-visible:after:outline-ring"
                >
                  View order{' '}
                  <time dateTime={order.createdAt}>{formatDateTime(order.createdAt)}</time>
                </Link>
                <StatusBadge status={order.status} />
                <div className="flex w-full flex-wrap justify-between gap-x-4 tabular-nums">
                  <p className="text-muted-foreground">
                    {order.itemCount} {order.itemCount === 1 ? 'item' : 'items'}
                  </p>
                  <p className="font-medium whitespace-nowrap">{formatPrice(order.total)}</p>
                </div>
              </li>
            ))}
          </ul>
          {data.totalPages > 1 && (
            <Pagination to="/orders" page={data.page + 1} totalPages={data.totalPages} />
          )}
        </div>
      )}
    </div>
  );
}
