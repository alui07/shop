import type { ReactNode } from 'react';
import { productPictureFor } from '@/lib/productImages';
import { cn } from '@/lib/utils';
import { ProductImage } from './ProductImage';

export function LineItem({
  slug,
  details,
  amounts,
  hasControls = false,
}: {
  slug: string;
  details: ReactNode;
  amounts: ReactNode;
  hasControls?: boolean;
}) {
  return (
    <li className="@container border-b py-4 first:pt-0">
      <div className="grid grid-cols-[4.5rem_minmax(0,1fr)] grid-rows-[auto_1fr] items-start gap-x-4 gap-y-3 sm:grid-cols-[6rem_minmax(0,1fr)] @xl:grid-cols-[6rem_minmax(0,1fr)_auto] @xl:grid-rows-none">
        <div className={cn('@xl:row-span-1', !hasControls && 'row-span-2')}>
          <ProductImage
            picture={productPictureFor(slug)}
            alt=""
            sizes="(min-width: 40rem) 96px, 72px"
          />
        </div>
        <div className="min-w-0 space-y-1 wrap-anywhere">{details}</div>
        <div
          className={cn(
            'min-w-0 tabular-nums',
            hasControls ? 'col-span-2 @xl:col-span-1' : '@xl:text-right',
          )}
        >
          {amounts}
        </div>
      </div>
    </li>
  );
}
