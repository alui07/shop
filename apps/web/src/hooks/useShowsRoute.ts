import { useMatches } from '@tanstack/react-router';
import { isWithin } from '@/lib/routeAreas';

/**
 * Whether the page on screen belongs to a route area. The router's location changes as soon as a
 * navigation starts, while the old page stays until the new one is ready; matches change with it.
 */
export function useShowsRoute(area: string): boolean {
  return useMatches({
    select: (matches) => matches.some(({ routeId }) => isWithin(routeId, area)),
  });
}
