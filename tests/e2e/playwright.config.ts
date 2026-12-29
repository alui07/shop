import { defineConfig, devices } from '@playwright/test';
import { demoOrigin, frontDoorOrigin, idpOrigin } from './specs/support/test';

const reportDir = process.env.E2E_REPORT_DIR ?? './reports';
const upstream = process.env.E2E_UPSTREAM;
const idpUpstream = process.env.E2E_IDP_UPSTREAM;
// Only the compose stack has a second API with demos on.
const demoUpstream = process.env.E2E_DEMO_UPSTREAM;
if (!upstream || !idpUpstream) {
  throw new Error(
    'E2E_UPSTREAM and E2E_IDP_UPSTREAM (host:port of the front door and of the identity provider) must be set',
  );
}

// Traces can hold session cookies and tokens, so GitHub Actions runs record none and video stays off everywhere.
const recordTraces = process.env.GITHUB_ACTIONS !== 'true';

const hostMappings = [
  `MAP ${new URL(frontDoorOrigin).host} ${upstream}`,
  `MAP ${new URL(idpOrigin).host} ${idpUpstream}`,
  ...(demoUpstream ? [`MAP ${new URL(demoOrigin).host} ${demoUpstream}`] : []),
];

const demoProject = {
  name: 'demo',
  dependencies: ['payment'],
  testMatch: /demo\.spec\.ts/,
  use: { ...devices['Desktop Chrome'], baseURL: demoOrigin },
};

export default defineConfig({
  testDir: './specs',
  forbidOnly: true,
  retries: 0,
  outputDir: `${reportDir}/artifacts`,
  reporter: [['list'], ['html', { outputFolder: `${reportDir}/html`, open: 'never' }]],
  use: {
    baseURL: frontDoorOrigin,
    launchOptions: {
      args: [`--host-resolver-rules=${hostMappings.join(', ')}`],
    },
    trace: recordTraces ? 'retain-on-failure' : 'off',
    video: 'off',
    screenshot: 'only-on-failure',
  },
  // The checkout spec buys as customer and admin and the payment spec (customer, a new registered user) runs after it. The write spec makes a product active for a moment, which would break the count-asserting public
  // specs, so it runs alone after them; the setup deactivates leftovers of an earlier run first. The demo spec buys seeded stock, so it runs last.
  projects: [
    {
      name: 'admin-cleanup',
      testMatch: /admin-cleanup\.setup\.ts/,
      use: { ...devices['Desktop Chrome'] },
    },
    {
      name: 'chromium',
      dependencies: ['admin-cleanup'],
      testIgnore: /(admin-writes|checkout|payment|demo)\.spec\.ts/,
      use: { ...devices['Desktop Chrome'] },
    },
    {
      name: 'admin-writes',
      dependencies: ['chromium'],
      testMatch: /admin-writes\.spec\.ts/,
      use: { ...devices['Desktop Chrome'] },
    },
    {
      name: 'checkout',
      dependencies: ['admin-writes'],
      testMatch: /checkout\.spec\.ts/,
      use: { ...devices['Desktop Chrome'] },
    },
    {
      name: 'payment',
      dependencies: ['checkout'],
      testMatch: /payment\.spec\.ts/,
      use: { ...devices['Desktop Chrome'] },
    },
    ...(demoUpstream ? [demoProject] : []),
  ],
});
