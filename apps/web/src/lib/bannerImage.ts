import { bannerPictureFrom } from './pictures';

export const bannerPicture = bannerPictureFrom(
  import.meta.glob<string>('../assets/banner/*.webp', {
    eager: true,
    query: '?url',
    import: 'default',
  }),
);
