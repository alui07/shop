import { useSyncExternalStore } from 'react';

/** Below Tailwind's `sm` breakpoint. */
export const PHONE_QUERY = '(width < 40rem)';

function phoneQuery(): MediaQueryList | undefined {
  // jsdom has no matchMedia.
  return typeof window.matchMedia === 'function' ? window.matchMedia(PHONE_QUERY) : undefined;
}

function subscribe(onChange: () => void) {
  const list = phoneQuery();
  list?.addEventListener('change', onChange);
  return () => list?.removeEventListener('change', onChange);
}

/** For the few places where the DOM order itself differs on phones, so CSS alone cannot do it. */
export function useIsPhone(): boolean {
  return useSyncExternalStore(subscribe, () => phoneQuery()?.matches === true);
}
