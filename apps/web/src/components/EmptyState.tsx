import { Link } from '@tanstack/react-router';

export function EmptyState({ message }: { message: string }) {
  return (
    <div className="space-y-2">
      <p>{message}</p>
      <Link to="/" activeOptions={{ exact: true }} className="inline-flex min-h-6 underline">
        Browse products
      </Link>
    </div>
  );
}
