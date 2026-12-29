import { Link } from '@tanstack/react-router';
import { PAGE_CONTAINER } from '@/lib/layout';
import { STORE_NAME } from '@/lib/store';

export function SiteFooter() {
  return (
    <footer className="border-t">
      <div
        className={`${PAGE_CONTAINER} flex flex-wrap items-center justify-between gap-x-6 gap-y-2 py-6 text-sm text-muted-foreground`}
      >
        <p>{STORE_NAME} is a portfolio demo. It takes no real orders or payments.</p>
        <Link to="/status" className="inline-flex min-h-6 items-center rounded-sm underline">
          Status
        </Link>
      </div>
    </footer>
  );
}
