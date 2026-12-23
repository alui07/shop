import { useLocation, useNavigate } from '@tanstack/react-router';
import { useId } from 'react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { useSearchDraft } from '@/hooks/useSearchDraft';
import { parseCatalogSearch } from '@/lib/catalogSearch';

export function HeaderSearch() {
  const inputId = useId();
  const navigate = useNavigate();
  const onCatalog = useLocation({ select: (location) => location.pathname === '/' });
  const appliedQuery = useLocation({
    select: (location) =>
      location.pathname === '/' ? (parseCatalogSearch(location.search).q ?? '') : '',
  });

  const { draft, setDraft, submit } = useSearchDraft(appliedQuery, (query) => {
    const q = query === '' ? undefined : query;
    void navigate({
      to: '/',
      search: onCatalog ? (previous) => ({ ...previous, q, page: undefined }) : { q },
    });
  });

  return (
    <form
      onSubmit={submit}
      role="search"
      className="relative w-full md:ml-auto md:w-auto md:max-w-85 md:min-w-48 md:flex-1"
    >
      <label htmlFor={inputId} className="sr-only">
        Search products
      </label>
      <Input
        id={inputId}
        type="search"
        placeholder="Search products"
        value={draft}
        maxLength={100}
        onChange={(event) => setDraft(event.target.value)}
        className="h-11 rounded-full bg-muted pr-12 pl-5 md:text-base"
      />
      <Button
        type="submit"
        variant="ghost"
        size="icon"
        aria-label="Search"
        className="absolute top-1 right-1 rounded-full hover:bg-border"
      >
        <svg
          aria-hidden="true"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="1.75"
          strokeLinecap="round"
          className="size-5"
        >
          <circle cx="11" cy="11" r="7" />
          <path d="m20 20-4-4" />
        </svg>
      </Button>
    </form>
  );
}
