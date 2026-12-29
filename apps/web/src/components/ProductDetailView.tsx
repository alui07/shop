import { useQuery } from '@tanstack/react-query';
import { Link, useLocation } from '@tanstack/react-router';
import { meQuery } from '@/api/session';
import type { components } from '@/api/schema';
import { buttonVariants } from '@/components/ui/button';
import { useDocumentTitle } from '@/hooks/useDocumentTitle';
import { parseCatalogSearch } from '@/lib/catalogSearch';
import { formatPrice } from '@/lib/price';
import { productPictureFor } from '@/lib/productImages';
import { cn } from '@/lib/utils';
import { AddToCart } from './AddToCart';
import { HomeLink } from './HomeLink';
import { ProductImage } from './ProductImage';
import { SignInLink } from './SignInLink';
import { TryDemoButton } from './TryDemoButton';

const MAIN_ACTION_CLASS = cn(buttonVariants({ size: 'lg' }), 'h-12 w-full text-base');

export function ProductDetailView({
  product,
}: {
  product: components['schemas']['ProductDetail'];
}) {
  useDocumentTitle(product.name);
  const { data: me } = useQuery(meQuery);
  const catalogSearch = useLocation({ select: ({ state }) => state.catalogSearch });

  return (
    <article className="space-y-4">
      <Link
        to="/"
        search={parseCatalogSearch(catalogSearch ?? {})}
        activeOptions={{ exact: true }}
        className="inline-flex min-h-6 items-center text-sm underline"
      >
        Back to products
      </Link>
      <div className="grid grid-cols-1 items-start gap-6 md:grid-cols-[minmax(0,3fr)_minmax(0,2fr)] md:gap-12">
        <ProductImage
          picture={productPictureFor(product.slug)}
          alt={product.name}
          sizes="(min-width: 90rem) 48rem, (min-width: 48rem) 55vw, 100vw"
          eager
        />
        <div className="space-y-6">
          <div className="space-y-1">
            <h1 className="text-2xl font-[650] break-words">{product.name}</h1>
            <HomeLink
              category={product.category.slug}
              className="inline-flex min-h-6 max-w-full items-center text-muted-foreground underline-offset-4 wrap-anywhere hover:underline"
            >
              {product.category.name}
            </HomeLink>
            <p className="pt-2 text-xl font-semibold break-words tabular-nums">
              {formatPrice(product.price)}
            </p>
          </div>
          <p className="max-w-[65ch] break-words whitespace-pre-line">{product.description}</p>
          {me?.authenticated === false &&
            (me.demoAvailable ? (
              <TryDemoButton className={MAIN_ACTION_CLASS} wrapperClassName="space-y-2" />
            ) : (
              <SignInLink className={MAIN_ACTION_CLASS}>Sign in to buy</SignInLink>
            ))}
          {me?.roles.includes('customer') && <AddToCart slug={product.slug} />}
        </div>
      </div>
    </article>
  );
}
