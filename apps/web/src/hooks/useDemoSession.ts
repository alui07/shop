import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useState } from 'react';
import { meQuery } from '@/api/session';

const RECHECK_MS = 30_000;

export type DemoSession =
  | { kind: 'unknown' | 'none' }
  | { kind: 'active'; endsAt: string }
  | { kind: 'ended'; canRestart: boolean };

/**
 * The server alone decides that a demo is over; the browser clock only chooses when to ask. A demo
 * seen in this tab is remembered in memory, so call this from a component that stays mounted.
 */
export function useDemoSession(): DemoSession {
  const queryClient = useQueryClient();
  const { data: me } = useQuery(meQuery);
  const endsAt = me?.demoEndsAt ?? null;
  const [seen, setSeen] = useState(false);

  if (endsAt !== null && !seen) {
    setSeen(true);
  } else if (seen && endsAt === null && me?.authenticated === true) {
    setSeen(false);
  }

  useEffect(() => {
    if (endsAt === null) {
      return undefined;
    }
    let timer: ReturnType<typeof setTimeout>;
    const recheckIn = (delay: number) => {
      timer = setTimeout(() => {
        void queryClient.invalidateQueries({ queryKey: meQuery.queryKey });
        recheckIn(RECHECK_MS);
      }, delay);
    };
    const remaining = new Date(endsAt).getTime() - Date.now();
    recheckIn(remaining > 0 ? remaining : RECHECK_MS);
    return () => clearTimeout(timer);
  }, [endsAt, queryClient]);

  if (me === undefined) {
    return { kind: 'unknown' };
  }
  if (endsAt !== null) {
    return { kind: 'active', endsAt };
  }
  return seen && !me.authenticated
    ? { kind: 'ended', canRestart: me.demoAvailable }
    : { kind: 'none' };
}
