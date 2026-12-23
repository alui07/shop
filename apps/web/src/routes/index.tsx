import { useSuspenseQuery } from '@tanstack/react-query';
import { createFileRoute } from '@tanstack/react-router';
import { categoriesQuery, productsQuery } from '@/api/catalog';
import { CatalogBanner } from '@/components/CatalogBanner';
import { CatalogFilters } from '@/components/CatalogFilters';
import { LoadingMessage } from '@/components/LoadingMessage';
import { ProductResults } from '@/components/ProductResults';
import { useDocumentTitle } from '@/hooks/useDocumentTitle';
import { bannerPicture } from '@/lib/bannerImage';
import { catalogHeading, isBareCatalog, productCount } from '@/lib/catalogHeading';
import { parseCatalogSearch } from '@/lib/catalogSearch';

export const Route = createFileRoute('/')({
  validateSearch: parseCatalogSearch,
  loaderDeps: ({ search }) => search,
  loader: async ({ context: { queryClient }, deps }) => {
    await Promise.all([
      queryClient.ensureQueryData(categoriesQuery),
      queryClient.ensureQueryData(productsQuery(deps)),
    ]);
  },
  component: CatalogPage,
  pendingComponent: () => <LoadingMessage text="Loading products" />,
});

function CatalogPage() {
  const search = Route.useSearch();
  const navigate = Route.useNavigate();
  const { data: categories } = useSuspenseQuery(categoriesQuery);
  const { data: results } = useSuspenseQuery(productsQuery(search));
  const heading = catalogHeading(search, categories);
  useDocumentTitle(heading);

  return (
    <div className="space-y-7">
      {isBareCatalog(search) && <CatalogBanner picture={bannerPicture} categories={categories} />}
      <div className="space-y-4">
        <h1 className="text-2xl font-[650] wrap-anywhere">{heading}</h1>
        <div className="flex flex-wrap items-center justify-between gap-x-6 gap-y-3">
          <p role="status" className="text-muted-foreground tabular-nums">
            {productCount(results.totalItems)}
          </p>
          <CatalogFilters
            search={search}
            categories={categories}
            onChange={(change) =>
              void navigate({ search: (previous) => ({ ...previous, ...change, page: undefined }) })
            }
          />
        </div>
        <ProductResults results={results} search={search} />
      </div>
    </div>
  );
}
