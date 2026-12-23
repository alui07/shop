import type { Picture } from '@/lib/pictures';
import { ImagePlaceholder } from './ImagePlaceholder';

export function ProductImage({
  picture,
  alt,
  sizes,
  eager = false,
}: {
  picture: Picture | undefined;
  alt: string;
  sizes: string;
  eager?: boolean;
}) {
  if (!picture) {
    return <ImagePlaceholder />;
  }
  return (
    <img
      src={picture.small}
      srcSet={`${picture.small} 400w, ${picture.large} 800w`}
      sizes={sizes}
      width={800}
      height={600}
      alt={alt}
      loading={eager ? 'eager' : 'lazy'}
      decoding="async"
      className="aspect-4/3 h-auto w-full rounded-lg bg-muted object-cover outline-1 -outline-offset-1 outline-black/10"
    />
  );
}
