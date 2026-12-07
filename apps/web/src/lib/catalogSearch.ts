import { z } from '@/lib/zod';

export const SORT_OPTIONS = [
  { value: 'relevance', label: 'Relevance' },
  { value: 'name', label: 'Name' },
  { value: 'price_asc', label: 'Price: low to high' },
  { value: 'price_desc', label: 'Price: high to low' },
] as const;

export type SortValue = (typeof SORT_OPTIONS)[number]['value'];

const SORT_VALUES = [
  'relevance',
  'name',
  'price_asc',
  'price_desc',
] as const satisfies Array<SortValue>;
const MAX_QUERY_LENGTH = 100;
const MAX_URL_PAGE = 10_001;
const MAX_CATEGORY_LENGTH = 100;
const DELETE_CHARACTER = 0x7f;

function hasNoControlCharacters(value: string): boolean {
  for (const character of value) {
    const code = character.charCodeAt(0);
    if (code < 0x20 || code === DELETE_CHARACTER) {
      return false;
    }
  }
  return true;
}

export const queryField = z
  .string()
  .trim()
  .min(1)
  .max(MAX_QUERY_LENGTH)
  .refine(hasNoControlCharacters)
  .optional()
  .catch(undefined);

export const pageField = z.coerce
  .number()
  .int()
  .min(2)
  .max(MAX_URL_PAGE)
  .optional()
  .catch(undefined);

const catalogSearchSchema = z.object({
  q: queryField,
  category: z
    .string()
    .trim()
    .min(1)
    .max(MAX_CATEGORY_LENGTH)
    .refine(hasNoControlCharacters)
    .optional()
    .catch(undefined),
  sort: z.enum(SORT_VALUES).optional().catch(undefined),
  page: pageField,
});

export type CatalogSearch = z.output<typeof catalogSearchSchema>;

export function parseCatalogSearch(raw: unknown): CatalogSearch {
  return catalogSearchSchema.parse(raw);
}
