import { useLocation } from '@tanstack/react-router';
import { z } from '@/lib/zod';

const loginFailedSearchSchema = z.object({ login: z.literal('failed') });

export function LoginFailedAlert() {
  const failed = useLocation({
    select: (location) => loginFailedSearchSchema.safeParse(location.search).success,
  });
  if (!failed) {
    return null;
  }
  return (
    <p role="alert" className="mb-4 rounded-md border border-destructive p-3 text-destructive">
      Sign-in failed. Please try again.
    </p>
  );
}
