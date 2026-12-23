import { useRouter } from '@tanstack/react-router';
import { useEffect, useRef } from 'react';

/** Keeps the current link centred in a sideways scrolling row. */
export function useCurrentLinkInView(current: string | null, linkCount: number) {
  const router = useRouter();
  const row = useRef<HTMLUListElement>(null);

  useEffect(() => {
    const list = row.current;
    const link = list?.querySelector<HTMLElement>('[aria-current="page"]');
    if (!list || !link) {
      return undefined;
    }
    // Moves only the row: scrollIntoView would also move the page when the header is off screen.
    const centre = () => {
      list.scrollLeft = link.offsetLeft - (list.clientWidth - link.offsetWidth) / 2;
    };
    // The router's scroll restoration puts the row's old position back after each navigation.
    const unsubscribe = router.subscribe('onRendered', centre);
    // The web font changes the width of the links. jsdom has no ResizeObserver.
    const observer = typeof ResizeObserver === 'undefined' ? undefined : new ResizeObserver(centre);
    observer?.observe(link);
    return () => {
      unsubscribe();
      observer?.disconnect();
    };
  }, [router, current, linkCount]);

  return row;
}
