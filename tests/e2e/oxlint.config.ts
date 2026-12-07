import cloudflare from '@cloudflare/oxlint-config';
import { defineConfig } from 'oxlint';

export default defineConfig({
  extends: [cloudflare],
  env: cloudflare.env,
  ignorePatterns: [...cloudflare.ignorePatterns, 'reports/**'],
  overrides: [
    {
      files: ['specs/**/*.ts'],
      rules: {
        'no-restricted-imports': [
          'error',
          {
            paths: [
              {
                name: '@playwright/test',
                importNames: ['test', 'expect'],
                message:
                  'Import test and expect from the support test module (specs/support/test.ts).',
              },
            ],
          },
        ],
      },
    },
    {
      files: ['specs/support/test.ts'],
      rules: {
        'no-restricted-imports': 'off',
        // Playwright fixtures hand their value to a callback named `use`, which the rule takes for React's use().
        'react/rules-of-hooks': 'off',
      },
    },
    {
      files: ['cluster/**/*.js'],
      globals: { __ENV: 'readonly' },
    },
    // Cleanup failures are logged, not thrown, so they never hide the error that ended a test. CI keeps no
    // HTML report, so the console is where they show. make cluster-e2e greps the k6 script's printed markers.
    {
      files: [
        'specs/admin-writes.spec.ts',
        'specs/checkout.spec.ts',
        'specs/payment.spec.ts',
        'cluster/limits-test.js',
      ],
      rules: { 'no-console': 'off' },
    },
  ],
});
