import { productPicture } from './pictures';

const files = import.meta.glob<string>('../assets/products/*.webp', {
  eager: true,
  query: '?url',
  import: 'default',
});

export const productPictureFor = (slug: string) => productPicture(files, slug);
