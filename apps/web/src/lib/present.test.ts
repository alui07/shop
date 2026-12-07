import { describe, expect, it } from 'vitest';
import { present } from './present';

describe('present', () => {
  it('returns a present value, including falsy ones', () => {
    expect(present(0, 'a count')).toBe(0);
    expect(present('', 'a label')).toBe('');
  });

  it.each([null, undefined])('throws for %s', (value) => {
    expect(() => present(value, 'a saved product')).toThrow('Expected a saved product');
  });
});
