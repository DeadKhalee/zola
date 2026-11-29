import type { Db } from '../db';
import { canonicalJson } from '../lib/crypto';

export interface AuditInput {
  actor: string | null; role: string | null; action: string; resourceType: string; resourceId?: string | null;
  before?: unknown; after?: unknown; reason?: string | null; approvalRef?: string | null; requestId?: string | null;
}

export async function audit(db: Db, a: AuditInput) {
  await db.query(`select audit_write($1,$2,$3,$4,$5,$6::jsonb,$7::jsonb,$8,$9,$10,null)`, [
    a.actor, a.role, a.action, a.resourceType, a.resourceId ?? null,
    a.before === undefined ? null : canonicalJson(a.before),
    a.after === undefined ? null : canonicalJson(a.after),
    a.reason ?? null, a.approvalRef ?? null, a.requestId ?? null,
  ]);
}
