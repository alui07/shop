import { describe, expect, it } from 'vitest';
import { errorMessage } from './FormField';

describe('errorMessage', () => {
  it('shows a server message as is', () => {
    expect(errorMessage('Slug is taken')).toBe('Slug is taken');
  });

  it('shows the message of a schema issue', () => {
    expect(errorMessage({ message: 'Required', path: ['name'] })).toBe('Required');
  });

  it.each([
    [{ code: 'custom' }, '[object Object]'],
    [{ message: 42 }, '[object Object]'],
    [null, 'null'],
  ])('falls back to the string form of %j', (error, expected) => {
    expect(errorMessage(error)).toBe(expected);
  });
});
