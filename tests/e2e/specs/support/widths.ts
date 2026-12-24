import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { sidewaysOverflow } from './catalog';
import { settle } from './csp';
import { expect } from './test';

const wcagTags = ['wcag2a', 'wcag2aa', 'wcag21aa', 'wcag22aa'];

// Call once the page shows its real content. The viewport is restored afterwards.
export async function expectAccessibleAtBothWidths(page: Page, label: string): Promise<void> {
  const original = page.viewportSize();
  try {
    for (const width of [320, 1280]) {
      await page.setViewportSize({ width, height: 800 });
      await settle(page);
      const context = `${label} at ${width}px`;
      if (width === 320) {
        expect(await sidewaysOverflow(page), context).toBeLessThanOrEqual(0);
      }
      const result = await new AxeBuilder({ page }).withTags(wcagTags).analyze();
      expect(result.violations, context).toEqual([]);
    }
  } finally {
    if (original) {
      await page.setViewportSize(original);
    }
  }
}
