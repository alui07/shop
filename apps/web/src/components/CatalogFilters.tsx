import { SORT_OPTIONS } from '@/lib/catalogSearch';
import type { CatalogSearch } from '@/lib/catalogSearch';
import { LabeledSelect } from './LabeledSelect';
import type { SelectOption } from './LabeledSelect';

const ALL_CATEGORIES = 'All categories';

export function CatalogFilters({
  search,
  categories,
  onChange,
}: {
  search: CatalogSearch;
  categories: ReadonlyArray<{ slug: string; name: string }>;
  onChange: (change: Partial<CatalogSearch>) => void;
}) {
  const categoryOptions: Array<SelectOption> = [
    { value: '', label: ALL_CATEGORIES },
    ...categories.map(({ slug, name }) => ({ value: slug, label: name })),
  ];

  return (
    <div className="grid w-full grid-cols-2 gap-3 sm:flex sm:w-auto sm:flex-wrap sm:gap-x-6">
      <LabeledSelect
        inline
        label="Category"
        value={search.category ?? ''}
        options={categoryOptions}
        onChange={(slug) => onChange({ category: slug === '' ? undefined : slug })}
      />
      <LabeledSelect
        inline
        label="Sort by"
        value={search.sort ?? (search.q ? 'relevance' : 'name')}
        options={SORT_OPTIONS}
        onChange={(sort) => onChange({ sort })}
      />
    </div>
  );
}
