import type { ReactNode } from 'react';
import { cn } from '@/lib/utils';

export function SummaryLayout({ children }: { children: ReactNode }) {
  return (
    <div className="grid grid-cols-1 items-start gap-8 lg:grid-cols-[minmax(0,1fr)_22rem] lg:gap-x-12">
      {children}
    </div>
  );
}

export function SummaryPanel({ className, children }: { className?: string; children: ReactNode }) {
  return (
    <div
      className={cn(
        'min-w-0 space-y-4 self-start rounded-xl bg-muted p-5 lg:sticky lg:top-6',
        className,
      )}
    >
      {children}
    </div>
  );
}
