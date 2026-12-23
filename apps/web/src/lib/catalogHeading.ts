import type { CatalogSearch } from './catalogSearch';

export function catalogHeading(
  { q, category }: CatalogSearch,
  categories: ReadonlyArray<{ slug: string; name: string }>,
): string {
  const categoryName = categories.find(({ slug }) => slug === category)?.name;
  if (category !== undefined && categoryName === undefined) {
    return 'Products';
  }
  if (q === undefined) {
    return categoryName === undefined ? 'All products' : `${categoryName} products`;
  }
  const subject = categoryName === undefined ? 'Products' : `${categoryName} products`;
  return `${subject} matching "${q}"`;
}

export function isBareCatalog({ q, category, sort, page }: CatalogSearch): boolean {
  return [q, category, sort, page].every((value) => value === undefined);
}

const pluralRules = new Intl.PluralRules('en');

export function productCount(total: number): string {
  return `${total} ${pluralRules.select(total) === 'one' ? 'product' : 'products'}`;
}
