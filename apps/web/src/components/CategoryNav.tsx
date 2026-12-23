import { useQuery } from '@tanstack/react-query';
import { useLocation } from '@tanstack/react-router';
import { useEffect, useRef } from 'react';
import { categoriesQuery } from '@/api/catalog';
import { parseCatalogSearch } from '@/lib/catalogSearch';
import { PAGE_CONTAINER } from '@/lib/layout';
import { HomeLink } from './HomeLink';

const LINK_CLASS =
  'inline-flex min-h-10 items-center border-b-2 border-transparent whitespace-nowrap hover:border-border aria-[current=page]:border-foreground aria-[current=page]:font-semibold';

export function CategoryNav() {
  const { data: categories = [], isError } = useQuery(categoriesQuery);
  const current = useLocation({
    select: (location) =>
      location.pathname === '/' ? (parseCatalogSearch(location.search).category ?? '') : null,
  });

  const row = useRef<HTMLUListElement>(null);
  // Scrolls only the row: scrollIntoView would also move the page when the header is off screen.
  useEffect(() => {
    const link = row.current?.querySelector<HTMLElement>('[aria-current="page"]');
    if (row.current && link) {
      row.current.scrollLeft = link.offsetLeft - (row.current.clientWidth - link.offsetWidth) / 2;
    }
  }, [current, categories.length]);

  // A failed refetch keeps the categories already on screen.
  if (isError && categories.length === 0) {
    return null;
  }

  return (
    <nav aria-label="Categories" className={PAGE_CONTAINER}>
      <ul
        ref={row}
        className="scroll-edge-fade relative -mx-1 flex min-h-12 gap-6 overflow-x-auto p-1"
      >
        <li>
          <HomeLink current={current === ''} className={LINK_CLASS}>
            All products
          </HomeLink>
        </li>
        {categories.map(({ slug, name }) => (
          <li key={slug}>
            <HomeLink category={slug} current={current === slug} className={LINK_CLASS}>
              {name}
            </HomeLink>
          </li>
        ))}
      </ul>
    </nav>
  );
}
