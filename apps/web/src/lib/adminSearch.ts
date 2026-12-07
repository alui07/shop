import { pageField, queryField } from '@/lib/catalogSearch';
import { z } from '@/lib/zod';

const adminSearchSchema = z.object({ q: queryField, page: pageField });

export type AdminSearch = z.output<typeof adminSearchSchema>;

export function parseAdminSearch(raw: unknown): AdminSearch {
  return adminSearchSchema.parse(raw);
}

const auditSearchSchema = z.object({ page: pageField });

export type AuditSearch = z.output<typeof auditSearchSchema>;

export function parseAuditSearch(raw: unknown): AuditSearch {
  return auditSearchSchema.parse(raw);
}
