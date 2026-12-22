// Shared harness for verify-shop journeys. Runs inside the Playwright runner container of the
// verify stack: the browser reaches the app as http://localhost:8088 and Keycloak as
// http://localhost:8089 through Chromium host mappings to the stack's nginx gateway.
const fs = require('node:fs');
const path = require('node:path');
const { chromium, expect } = require('@playwright/test');

const origin = 'http://localhost:8088';
const idpOrigin = 'http://localhost:8089';
const mailpitUrl = 'http://mailpit:8025';
const evidenceDir = process.env.EVIDENCE_DIR ?? '/evidence';

const accounts = {
  customer: { email: 'customer@example.test', passwordVariable: 'SHOP_TEST_CUSTOMER_PASSWORD' },
  admin: { email: 'admin@example.test', passwordVariable: 'SHOP_TEST_ADMIN_PASSWORD' },
};

let step = 0;
const log = [];

function note(message) {
  const line = `${new Date().toISOString()} ${message}`;
  log.push(line);
  console.log(line);
  fs.writeFileSync(path.join(evidenceDir, 'steps.log'), `${log.join('\n')}\n`);
}

async function shot(page, label) {
  step += 1;
  const file = `${String(step).padStart(2, '0')}-${label}.png`;
  await page.screenshot({ path: path.join(evidenceDir, file), fullPage: true });
  note(`screenshot ${file} at ${page.url()}`);
}

function saveJson(name, value) {
  fs.writeFileSync(path.join(evidenceDir, `${name}.json`), `${JSON.stringify(value, null, 2)}\n`);
  note(`saved ${name}.json`);
}

async function openBrowser() {
  const browser = await chromium.launch({
    args: ['--host-resolver-rules=MAP localhost:8088 gateway:8080, MAP localhost:8089 gateway:8089'],
  });
  const context = await browser.newContext({ baseURL: origin, viewport: { width: 1280, height: 900 } });
  const page = await context.newPage();
  page.on('console', (m) => m.type() === 'error' && note(`browser console error: ${m.text()}`));
  return { browser, context, page };
}

// Signs in through the header link and Keycloak's own form, as a user does. Never logs the password.
async function signIn(page, role) {
  const password = process.env[accounts[role].passwordVariable];
  if (!password) throw new Error(`${accounts[role].passwordVariable} is not set in the runner`);
  await page.goto('/');
  await page.getByRole('banner').getByRole('link', { name: 'Sign in' }).click();
  await expect(page).toHaveURL(new RegExp(`^${idpOrigin}/realms/shop/`));
  await page.getByLabel(/email/i).fill(accounts[role].email);
  await page.getByLabel('Password', { exact: true }).fill(password);
  await page.getByRole('button', { name: 'Sign in' }).click();
  await expect(page.getByRole('button', { name: 'Sign out' })).toBeVisible();
  note(`signed in as ${accounts[role].email}`);
  return accounts[role].email;
}

// Reads JSON as the SPA does (same origin, session cookie); for evidence, not for acting.
async function apiGet(page, apiPath) {
  return page.evaluate(async (target) => {
    const response = await fetch(target);
    return { status: response.status, body: await response.json().catch(() => null) };
  }, apiPath);
}

async function waitForMail(query, timeoutMs = 30_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const response = await fetch(`${mailpitUrl}/api/v1/search?query=${encodeURIComponent(query)}&limit=50`);
    const found = await response.json();
    if (found.messages?.length) return found.messages;
    if (Date.now() > deadline) throw new Error(`no mail for "${query}" within ${timeoutMs} ms`);
    await new Promise((r) => setTimeout(r, 1000));
  }
}

// Runs a journey, screenshots the failing page, and sets the exit code. The journey gets { page, context, browser }.
async function journey(name, body) {
  fs.mkdirSync(evidenceDir, { recursive: true });
  note(`journey ${name} start`);
  const session = await openBrowser();
  try {
    await body(session);
    note(`journey ${name} PASS`);
  } catch (error) {
    note(`journey ${name} FAIL: ${error && error.message ? error.message.split('\n')[0] : error}`);
    await shot(session.page, 'failure').catch(() => {});
    fs.writeFileSync(path.join(evidenceDir, 'failure.txt'), String(error && error.stack ? error.stack : error));
    process.exitCode = 1;
  } finally {
    await session.browser.close();
  }
}

module.exports = { expect, origin, idpOrigin, journey, note, shot, saveJson, signIn, apiGet, waitForMail };
