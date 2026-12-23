import { describe, expect, it } from 'vitest';
import { catalogHeading, isBareCatalog, productCount } from './catalogHeading';

const categories = [{ slug: 'kitchen', name: 'Kitchen' }];

describe('catalogHeading', () => {
  it.each([
    [{}, 'All products'],
    [{ page: 3, sort: 'price_asc' as const }, 'All products'],
    [{ category: 'kitchen' }, 'Kitchen products'],
    [{ q: 'oak' }, 'Products matching "oak"'],
    [{ q: 'oak', category: 'kitchen' }, 'Kitchen products matching "oak"'],
    [{ category: 'nowhere' }, 'Products'],
    [{ q: 'oak', category: 'nowhere' }, 'Products'],
  ])('names %j as %s', (search, heading) => {
    expect(catalogHeading(search, categories)).toBe(heading);
  });
});

describe('isBareCatalog', () => {
  it('is true only without a query, category, sort and page', () => {
    expect(isBareCatalog({})).toBe(true);
    for (const search of [{ q: 'a' }, { category: 'a' }, { sort: 'name' as const }, { page: 2 }]) {
      expect(isBareCatalog(search)).toBe(false);
    }
  });
});

describe('productCount', () => {
  it('uses the singular for one product only', () => {
    expect([0, 1, 2].map(productCount)).toEqual(['0 products', '1 product', '2 products']);
  });
});
