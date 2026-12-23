import { describe, expect, it } from 'vitest';
import { bannerPictureFrom, productPicture } from './pictures';

const files = {
  '../assets/products/watering-can-400.webp': '/assets/watering-can-400.abc.webp',
  '../assets/products/watering-can-800.webp': '/assets/watering-can-800.def.webp',
  '../assets/products/desk-lamp-400.webp': '/assets/desk-lamp-400.ghi.webp',
  '../assets/banner/banner-640.webp': '/assets/banner-640.webp',
  '../assets/banner/banner-1024.webp': '/assets/banner-1024.webp',
};

describe('productPicture', () => {
  it('finds both sizes of a product by its exact slug', () => {
    expect(productPicture(files, 'watering-can')).toEqual({
      small: '/assets/watering-can-400.abc.webp',
      large: '/assets/watering-can-800.def.webp',
    });
    expect(productPicture(files, 'can')).toBeUndefined();
  });

  it('finds nothing when a size is missing or there are no files', () => {
    expect(productPicture(files, 'desk-lamp')).toBeUndefined();
    expect(productPicture({}, 'watering-can')).toBeUndefined();
  });
});

describe('bannerPictureFrom', () => {
  it('finds the banner sizes, or nothing without them', () => {
    expect(bannerPictureFrom(files)).toEqual({
      small: '/assets/banner-640.webp',
      large: '/assets/banner-1024.webp',
    });
    expect(bannerPictureFrom({})).toBeUndefined();
  });
});
