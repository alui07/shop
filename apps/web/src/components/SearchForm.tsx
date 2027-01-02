import { useId } from 'react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { useSearchDraft } from '@/hooks/useSearchDraft';

export function SearchForm({
  initialQuery,
  onSearch,
}: {
  initialQuery: string;
  onSearch: (query: string) => void;
}) {
  const inputId = useId();
  const hintId = useId();
  const { draft, setDraft, submit } = useSearchDraft(initialQuery, onSearch);

  return (
    <form onSubmit={submit} role="search" className="flex flex-col gap-1">
      <label htmlFor={inputId} className="text-sm font-medium">
        Search products
      </label>
      <div className="flex gap-2">
        <Input
          id={inputId}
          type="search"
          value={draft}
          maxLength={100}
          aria-describedby={hintId}
          onChange={(event) => setDraft(event.target.value)}
        />
        <Button type="submit">Search</Button>
      </div>
      <p id={hintId} className="text-xs text-muted-foreground">
        Matches any part of a product&apos;s name or slug.
      </p>
    </form>
  );
}
