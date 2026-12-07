/** Returns a value the surrounding flow guarantees, and fails loudly if that guarantee is ever broken. */
export function present<T>(value: T | null | undefined, what: string): T {
  if (value === null || value === undefined) {
    throw new Error(`Expected ${what}`);
  }
  return value;
}
