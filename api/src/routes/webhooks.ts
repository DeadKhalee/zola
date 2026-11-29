import express, { Router } from 'express';
import { randomUUID } from 'crypto';
import { q, tx } from '../db';
import { AppError } from '../errors';
import { sha256 } from '../lib/crypto';
import { getProvider } from '../providers';

export const webhooks = Router();

/**
 * Provider webhooks: raw body, signature + timestamp verified, deduplicated by provider event id,
 * persisted, then acknowledged quickly. Business processing happens asynchronously in the worker (outbox).
 * A webhook never trusts the client app and never mutates money without the SQL functions' own checks.
 */
webhooks.post('/webhooks/:provider', express.raw({ type: '*/*', limit: '256kb' }), async (req, res, next) => {
  try {
    const provider = getProvider(req.params.provider);
    if (!provider) throw new AppError('NOT_FOUND', 404, 'Unknown provider.');
    const raw: Buffer = Buffer.isBuffer(req.body) ? req.body : Buffer.from(JSON.stringify(req.body ?? {}));
    const bodyHash = sha256(raw);
    const v = provider.verifyWebhook(raw, req.headers);
    if (!v.valid) {
      await q(`insert into provider_webhook_events (provider_code, provider_event_id, event_type, signature_valid, body_hash, processing_state, failure_code, correlation_id)
               values ($1,$2,'invalid',false,$3,'ignored',$4,$5)`, [provider.code, 'invalid:' + randomUUID(), bodyHash, v.reason ?? 'INVALID', req.id]);
      throw new AppError('INVALID_SIGNATURE', 401, 'Invalid webhook signature.');
    }
    let fresh = 0, dup = 0;
    for (const ev of v.events) {
      await tx(async (c) => {
        const ins = await c.query(
          `insert into provider_webhook_events (provider_code, provider_event_id, event_type, external_ref, signature_valid, event_at, body_hash, payload, correlation_id)
           values ($1,$2,$3,$4,true,$5,$6,$7::jsonb,$8) on conflict (provider_code, provider_event_id) do nothing returning id`,
          [provider.code, ev.id, ev.type, (ev.data as any).txn_ref ?? (ev.data as any).payout_id ?? (ev.data as any).case_ref ?? null,
           ev.at ?? null, bodyHash, JSON.stringify(ev.data), req.id]);
        if (!ins.rowCount) { dup++; return; }
        fresh++;
        await c.query(`select outbox_enqueue('webhook.process','provider_webhook_event',$1,$2::jsonb,$3)`,
          [ins.rows[0].id, JSON.stringify({ event_id: ins.rows[0].id }), 'webhook:' + ins.rows[0].id]);
      });
    }
    res.status(202).json({ data: { received: fresh, duplicates: dup }, meta: { request_id: req.id } });
  } catch (e) { next(e); }
});
