import { useQuery } from '@tanstack/react-query';
import { useId } from 'react';
import { orderEmailQuery } from '@/api/orders';
import { ErrorAlert } from './ErrorAlert';
import { LoadingMessage } from './LoadingMessage';

export function OrderEmailPreview({ orderId }: { orderId: string }) {
  const headingId = useId();
  const { data: email, error, isPending } = useQuery(orderEmailQuery(orderId));

  return (
    <section aria-labelledby={headingId} className="max-w-3xl space-y-3 pt-6">
      <h2 id={headingId} className="text-[1.375rem] font-semibold">
        Preview of the email we send
      </h2>
      {isPending && <LoadingMessage text="Loading email preview" />}
      {error && <ErrorAlert>The email preview could not be loaded.</ErrorAlert>}
      {email && (
        <>
          <dl className="grid grid-cols-[auto_minmax(0,1fr)] gap-x-4 gap-y-1 text-sm wrap-anywhere">
            <dt className="text-muted-foreground">From</dt>
            <dd>{email.from}</dd>
            <dt className="text-muted-foreground">To</dt>
            <dd>{email.to}</dd>
            <dt className="text-muted-foreground">Subject</dt>
            <dd>{email.subject}</dd>
          </dl>
          <p className="wrap-anywhere whitespace-pre-wrap">{email.text}</p>
        </>
      )}
    </section>
  );
}
