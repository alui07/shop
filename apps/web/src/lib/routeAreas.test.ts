import { expect, it } from 'vitest';
import { isWithin } from './routeAreas';

it('matches the base path and what is below it, not lookalikes', () => {
  expect(isWithin('/admin', '/admin')).toBe(true);
  expect(isWithin('/admin/audit', '/admin')).toBe(true);
  expect(isWithin('/administrator', '/admin')).toBe(false);
});
