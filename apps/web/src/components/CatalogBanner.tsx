import { Link } from '@tanstack/react-router';
import { buttonVariants } from '@/components/ui/button';
import type { Picture } from '@/lib/pictures';
import { cn } from '@/lib/utils';

const FEATURED_CATEGORY = 'garden';

export function CatalogBanner({
  picture,
  categories,
}: {
  picture: Picture | undefined;
  categories: ReadonlyArray<{ slug: string }>;
}) {
  const hasFeatured = categories.some(({ slug }) => slug === FEATURED_CATEGORY);

  return (
    <div className="overflow-hidden rounded-xl bg-muted flex flex-row-reverse justify-end sm:min-h-96">
      {picture && (
        <img
          src={picture.small}
          srcSet={`${picture.small} 640w, ${picture.large} 1024w`}
          sizes="(min-width: 90rem) 54rem, 60vw"
          width={1024}
          height={512}
          alt=""
          fetchPriority="high"
          className="w-0 flex-1 object-cover"
        />
      )}
      <div className="flex min-w-0 flex-col items-start justify-center gap-4 bg-primary p-5 text-primary-foreground sm:gap-7 sm:px-10 lg:px-16">
        <p className="max-w-[11ch] text-2xl sm:text-[clamp(2.5rem,4vw,3.375rem)] leading-[1.08] font-[650] tracking-[-0.02em] text-balance">
          Useful things for the garden
        </p>
        {hasFeatured && (
          <Link
            to="/"
            search={{ category: FEATURED_CATEGORY }}
            className={cn(
              buttonVariants({ variant: 'secondary', size: 'lg' }),
              'h-auto min-h-11 max-w-full bg-background whitespace-normal px-5 text-base font-semibold hover:bg-muted sm:min-h-13 sm:px-7 sm:text-xl',
              'focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-primary-foreground focus-visible:outline-solid',
            )}
          >
            Shop garden
          </Link>
        )}
      </div>
    </div>
  );
}
