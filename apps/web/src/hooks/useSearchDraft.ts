import { useState } from 'react';
import type { SyntheticEvent } from 'react';

/** Keeps the search input in step with the applied query without remounting it, so focus stays. */
export function useSearchDraft(query: string, onSearch: (query: string) => void) {
  const [draft, setDraft] = useState(query);
  const [applied, setApplied] = useState(query);
  if (query !== applied) {
    setApplied(query);
    setDraft(query);
  }

  const submit = (event: SyntheticEvent<HTMLFormElement>) => {
    event.preventDefault();
    const trimmed = draft.trim();
    setDraft(trimmed);
    onSearch(trimmed);
  };

  return { draft, setDraft, submit };
}
