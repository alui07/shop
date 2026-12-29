import { defineConfig, devices } from '@playwright/test';
import { forwarded, origin, publicHost, publicNode } from './env';

const reportDir = process.env.E2E_REPORT_DIR ?? '../reports/public';
// specs/support/mailpit.ts reads this; here Mailpit is reached only through the tunnel.
process.env.E2E_MAILPIT_URL = forwarded.mailpit;

// Traces can hold session cookies, so GitHub Actions runs record none.
const recordTraces = process.env.GITHUB_ACTIONS !== 'true';

// Ports are explicit: a rule without one would also catch :8089.
const mapped = (rules: Record<number, string>) => ({
  args: [
    `--host-resolver-rules=${Object.entries(rules)
      .map(([port, target]) => `MAP ${publicHost}:${port} ${target}`)
      .join(', ')}`,
  ],
});

export default defineConfig({
  testDir: '.',
  forbidOnly: true,
  retries: 0,
  workers: 1,
  outputDir: `${reportDir}/artifacts`,
  reporter: [['list'], ['html', { outputFolder: `${reportDir}/html`, open: 'never' }]],
  use: {
    ...devices['Desktop Chrome'],
    baseURL: origin,
    // The local proof's certificate is self-signed.
    ignoreHTTPSErrors: true,
    trace: recordTraces ? 'retain-on-failure' : 'off',
    video: 'off',
    screenshot: 'only-on-failure',
  },
  projects: [
    {
      name: 'public',
      testMatch: /(demo|raw-client|edge|public)\.spec\.ts/,
      use: {
        launchOptions: mapped({
          443: `${publicNode}:443`,
          80: `${publicNode}:80`,
          8089: `${publicNode}:8089`,
        }),
      },
    },
    {
      name: 'private',
      testMatch: /private\.spec\.ts/,
      // A trace would record the owner's password in the sign-in request.
      use: {
        trace: 'off',
        launchOptions: mapped({
          443: `${forwarded.https.address}:${forwarded.https.port}`,
          8089: `${forwarded.idp.address}:${forwarded.idp.port}`,
        }),
      },
    },
  ],
});
