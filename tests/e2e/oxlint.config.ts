import cloudflare from '@cloudflare/oxlint-config';
import { defineConfig } from 'oxlint';

export default defineConfig({
  extends: [cloudflare],
  env: cloudflare.env,
  ignorePatterns: [...cloudflare.ignorePatterns, 'reports/**'],
  // Temporary: newly failing preset rules, evaluated one per commit.
  rules: {
    curly: 'off',
    'import/consistent-type-specifier-style': 'off',
    'no-console': 'off',
    'no-promise-executor-return': 'off',
    'quality/no-chained-type-assertions': 'off',
    'quality/no-known-value-widening': 'off',
    'quality/no-unsafe-dictionary-type': 'off',
    'react/rules-of-hooks': 'off',
    'typescript/array-type': 'off',
    'typescript/no-unsafe-type-assertion': 'off',
    'unicorn/numeric-separators-style': 'off',
    'unicorn/prefer-string-replace-all': 'off',
  },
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
      rules: { 'no-restricted-imports': 'off' },
    },
    {
      files: ['cluster/**/*.js'],
      globals: { __ENV: 'readonly' },
    },
  ],
});
