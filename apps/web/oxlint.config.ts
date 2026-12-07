import cloudflare from '@cloudflare/oxlint-config';
import { defineConfig } from 'oxlint';

export default defineConfig({
  extends: [cloudflare],
  env: cloudflare.env,
  ignorePatterns: [
    ...cloudflare.ignorePatterns,
    'dist/**',
    'coverage/**',
    'src/routeTree.gen.ts',
    'src/api/schema.d.ts',
  ],
  // Temporary: newly failing preset rules, evaluated one per commit.
  rules: {
    curly: 'off',
    'import/consistent-type-specifier-style': 'off',
    'import/no-namespace': 'off',
    'no-promise-executor-return': 'off',
    'quality/no-chained-type-assertions': 'off',
    'quality/no-known-value-widening': 'off',
    'quality/no-object-parameters': 'off',
    'quality/no-unknown-returns': 'off',
    'quality/no-unsafe-dictionary-type': 'off',
    'typescript/array-type': 'off',
    'typescript/no-misused-spread': 'off',
    'typescript/no-unnecessary-type-assertion': 'off',
    'typescript/no-unsafe-type-assertion': 'off',
    'unicorn/consistent-function-scoping': 'off',
    'unicorn/numeric-separators-style': 'off',
    'unicorn/prefer-set-has': 'off',
    'unicorn/prefer-string-raw': 'off',
    'unicorn/prefer-top-level-await': 'off',
  },
  overrides: [
    {
      files: ['src/**/*.{ts,tsx}'],
      rules: {
        'no-restricted-imports': [
          'error',
          {
            paths: [
              {
                name: 'zod',
                message: "Import z from '@/lib/zod' so the CSP-safe jitless config applies.",
              },
            ],
          },
        ],
      },
    },
    {
      files: ['src/lib/zod.ts'],
      rules: { 'no-restricted-imports': 'off' },
    },
    // Temporary: the preset re-enables this rule for TypeScript files.
    {
      files: ['**/*.{ts,tsx,mts,cts}'],
      rules: { 'typescript/only-throw-error': 'off' },
    },
  ],
});
