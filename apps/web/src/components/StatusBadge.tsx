import type { components } from '@/api/schema';
import { STATUS_LABELS } from '@/lib/orderStatus';
import { cn } from '@/lib/utils';

type OrderStatus = components['schemas']['Order']['status'];

const WARNING = 'bg-warning-surface text-warning';
const NEUTRAL = 'bg-muted text-foreground';

const TONES: Record<OrderStatus, string> = {
  PENDING_PAYMENT: WARNING,
  REFUND_PENDING: WARNING,
  PAID: 'bg-success-surface text-success',
  CANCELLED: NEUTRAL,
  EXPIRED: NEUTRAL,
  REFUNDED: NEUTRAL,
};

export function StatusBadge({ status }: { status: OrderStatus }) {
  return (
    <p>
      <span className="sr-only">Status: </span>
      <span
        className={cn('inline-block rounded-md px-2 py-0.5 text-sm font-medium', TONES[status])}
      >
        {STATUS_LABELS[status]}
      </span>
    </p>
  );
}
