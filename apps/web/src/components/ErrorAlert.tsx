import type { ComponentProps } from 'react';
import { cn } from '@/lib/utils';

export function ErrorAlert({ className, ...props }: ComponentProps<'div'>) {
  return (
    <div
      role="alert"
      className={cn('rounded-md border border-destructive p-3 text-sm wrap-anywhere', className)}
      {...props}
    />
  );
}
