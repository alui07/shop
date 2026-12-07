import type { Page } from '@playwright/test';

declare global {
  interface Window {
    /** Bound by page.exposeFunction below; absent until the binding is installed. */
    reportCspViolation?: (violation: CspViolation) => void;
  }
}

export interface CspViolation {
  directive: string;
  blockedUri: string;
  sourceFile: string;
  line: number;
  sample: string;
}

export interface ConsoleError {
  text: string;
  url: string;
}

export interface BrowserDiagnostics {
  cspViolations: Array<CspViolation>;
  consoleErrors: Array<ConsoleError>;
  pageErrors: Array<string>;
}

// Registered before navigation: the init script runs in every new document and reports each
// securitypolicyviolation event through a binding, so violations survive full page loads.
export async function collectBrowserDiagnostics(page: Page): Promise<BrowserDiagnostics> {
  const diagnostics: BrowserDiagnostics = { cspViolations: [], consoleErrors: [], pageErrors: [] };

  await page.exposeFunction('reportCspViolation', (violation: CspViolation) => {
    diagnostics.cspViolations.push(violation);
  });
  await page.addInitScript(() => {
    document.addEventListener('securitypolicyviolation', (event) => {
      window.reportCspViolation?.({
        directive: event.effectiveDirective,
        blockedUri: event.blockedURI,
        sourceFile: event.sourceFile,
        line: event.lineNumber,
        sample: event.sample,
      });
    });
  });

  page.on('console', (message) => {
    if (message.type() === 'error') {
      diagnostics.consoleErrors.push({ text: message.text(), url: message.location().url });
    }
  });
  page.on('pageerror', (error) => diagnostics.pageErrors.push(error.message));

  return diagnostics;
}

// Violation reports travel through an asynchronous binding, so let the page go quiet before asserting.
export async function settle(page: Page): Promise<void> {
  await page.waitForLoadState('networkidle');
  await page.evaluate(
    () =>
      new Promise((resolve) => {
        setTimeout(resolve, 250);
      }),
  );
}

// Chromium ignores COOP on plain http outside localhost; the test stack is http://gateway:8080.
export const isInsecureOriginNotice = (error: ConsoleError) =>
  error.text.startsWith('The Cross-Origin-Opener-Policy header has been ignored');

export const isFailedLoadOf = (error: ConsoleError, status: number, urlPart: string) =>
  error.text.includes(`status of ${status}`) && error.url.includes(urlPart);
