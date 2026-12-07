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
    'import/no-namespace': 'off',
    'quality/no-object-parameters': 'off',
    'quality/no-unknown-returns': 'off',
    'unicorn/prefer-set-has': 'off',
    'unicorn/prefer-string-raw': 'off',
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
    // The rule is not type-aware: it reads zod's schema fallback `.catch(value)` as a promise chain.
    {
      files: ['src/lib/catalogSearch.ts', 'src/routes/admin.products.$id.tsx'],
      rules: { 'unicorn/prefer-top-level-await': 'off' },
    },
    // Temporary: the preset re-enables this rule for TypeScript files.
    {
      files: ['**/*.{ts,tsx,mts,cts}'],
      rules: { 'typescript/only-throw-error': 'off' },
    },
  ],
});
