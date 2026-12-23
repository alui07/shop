import { Link } from '@tanstack/react-router';
import type { components } from '@/api/schema';
import type { CatalogSearch } from '@/lib/catalogSearch';
import { Pagination } from './Pagination';
import { ProductCard } from './ProductCard';

type ProductPage = components['schemas']['ProductPage'];

const WIDEST_ROW = 4;

function NoMatches({ search: { q, category } }: { search: CatalogSearch }) {
  return (
    <div className="space-y-2 py-8">
      <p className="text-lg font-semibold">No products match</p>
      {q !== undefined && (
        <p className="text-muted-foreground">Search matches whole words, not parts of words.</p>
      )}
      {q !== undefined && category !== undefined ? (
        <Link
          to="/"
          search={(previous) => ({ ...previous, category: undefined, page: undefined })}
          className="inline-block underline"
        >
          Search all categories
        </Link>
      ) : (
        <Link to="/" className="inline-block underline">
          View all products
        </Link>
      )}
    </div>
  );
}

export function ProductResults({
  results,
  search,
}: {
  results: ProductPage;
  search: CatalogSearch;
}) {
  if (results.totalItems === 0) {
    return <NoMatches search={search} />;
  }
  if (results.items.length === 0) {
    return (
      <p>
        No products on this page.{' '}
        <Link
          to="/"
          search={(previous) => ({ ...previous, page: undefined })}
          className="underline"
        >
          Back to first page
        </Link>
      </p>
    );
  }
  return (
    <div className="space-y-10">
      <ul className="grid list-none grid-cols-2 gap-x-4 gap-y-8 sm:gap-x-6 md:grid-cols-3 lg:grid-cols-4">
        {results.items.map((product, index) => (
          <li key={product.slug} className="min-w-0">
            <ProductCard product={product} search={search} eager={index < WIDEST_ROW} />
          </li>
        ))}
      </ul>
      {results.totalPages > 1 && (
        <Pagination page={results.page + 1} totalPages={results.totalPages} />
      )}
    </div>
  );
}
