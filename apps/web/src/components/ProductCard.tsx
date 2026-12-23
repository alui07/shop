import { Link } from '@tanstack/react-router';
import { formatPrice } from '@/lib/price';
import { productPictureFor } from '@/lib/productImages';
import { ProductImage } from './ProductImage';
import type { components } from '@/api/schema';
import type { CatalogSearch } from '@/lib/catalogSearch';

const SIZES = '(min-width: 90rem) 20rem, (min-width: 64rem) 22vw, (min-width: 48rem) 30vw, 45vw';

export function ProductCard({
  product,
  search,
  eager,
}: {
  product: components['schemas']['ProductSummary'];
  search: CatalogSearch;
  eager: boolean;
}) {
  return (
    <article className="group relative flex h-full flex-col gap-1 rounded-lg outline-offset-4 outline-ring has-focus-visible:outline-2">
      <div className="mb-2">
        <ProductImage
          picture={productPictureFor(product.slug)}
          alt=""
          sizes={SIZES}
          eager={eager}
        />
      </div>
      <h2 className="text-lg leading-snug font-medium break-words sm:text-xl">
        <Link
          to="/products/$slug"
          params={{ slug: product.slug }}
          state={{ catalogSearch: search }}
          className="underline-offset-4 group-hover:underline after:absolute after:inset-0 focus-visible:outline-none"
        >
          {product.name}
        </Link>
      </h2>
      <p className="text-sm break-words text-muted-foreground">{product.category.name}</p>
      <p className="font-medium break-words tabular-nums" data-testid="price">
        {formatPrice(product.price)}
      </p>
    </article>
  );
}
