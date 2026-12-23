import { cleanup, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it } from 'vitest';
import { ProductImage } from './ProductImage';

afterEach(cleanup);

const picture = { small: '/a-400.webp', large: '/a-800.webp' };

describe('ProductImage', () => {
  it('offers both sizes and loads lazily by default', () => {
    render(<ProductImage picture={picture} alt="Watering Can" sizes="50vw" />);

    const image = screen.getByRole('img', { name: 'Watering Can' });

    expect(image.getAttribute('srcset')).toBe('/a-400.webp 400w, /a-800.webp 800w');
    expect(image.getAttribute('sizes')).toBe('50vw');
    expect([image.getAttribute('width'), image.getAttribute('height')]).toEqual(['800', '600']);
    expect(image.getAttribute('loading')).toBe('lazy');
  });

  it('loads eagerly when asked', () => {
    render(<ProductImage picture={picture} alt="Watering Can" sizes="50vw" eager />);

    expect(screen.getByRole('img').getAttribute('loading')).toBe('eager');
  });

  it('draws a decorative placeholder without a picture', () => {
    render(<ProductImage picture={undefined} alt="Watering Can" sizes="50vw" />);

    expect(screen.queryByRole('img')).toBeNull();
    expect(screen.getByTestId('image-placeholder').getAttribute('aria-hidden')).toBe('true');
  });
});
