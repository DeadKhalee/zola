import { q } from '../db';
import { pollPayout, retrySubmitPayout, screenPayout, submitPayout } from './payouts';
import { runVerification } from './verification';
import { processWebhookEvent } from './webhooks';
import { nextPayoutProcessingStart } from './business_hours';

async function handle(ev: any) {
  const p = ev.payload ?? {};
  switch (ev.event_type) {
    case 'payout.screen': return screenPayout(p.payout_id);
    case 'payout.submit': return submitPayout(p.payout_id);
    case 'payout.retry_submit': return retrySubmitPayout(p.payout_id);
    case 'payout.poll': return pollPayout(p.payout_id);
    case 'task.verify_requested': return runVerification(p.submission_id);
    case 'webhook.process': return processWebhookEvent(p.event_id);
    case 'notification.send':
      // in-app record; email/SMS/push dispatch attaches here (no sensitive identity/financial data in payloads)
      await q(`insert into notifications (user_id, template_code, related_resource_type, related_resource_id, state, sent_at, source_event_id)
               values ($1,$2,$3,$4,'sent',now(),$5) on conflict (source_event_id) where source_event_id is not null do nothing`, [p.user_id, p.template, p.resource_type ?? null, p.resource_id ?? null, ev.id]);
      return;
    default:
      console.warn(JSON.stringify({ level: 'warn', msg: 'unknown outbox event', type: ev.event_type }));
  }
}

/** At-least-once delivery with leases; handlers are idempotent. Failures back off and eventually dead-letter. */
export async function processOutbox(limit = 20): Promise<{ ok: number; failed: number }> {
  const rows = (await q(`select * from outbox_claim($1, 60)`, [limit])).rows;
  let ok = 0, failed = 0;
  for (const ev of rows) {
    try {
      if (['payout.submit', 'payout.retry_submit'].includes(ev.event_type)) {
        const nextWindow = nextPayoutProcessingStart();
        if (nextWindow) {
          await q(`update outbox_events set state='pending', available_at=$2, lease_until=null where id=$1 and state='leased'`, [ev.id, nextWindow.toISOString()]);
          continue;
        }
      }
      await handle(ev);
      await q(`select outbox_complete($1)`, [ev.id]);
      ok++;
    } catch (e: any) {
      failed++;
      console.error(JSON.stringify({ level: 'error', msg: 'outbox handler failed', type: ev.event_type, id: ev.id, err: String(e.message).slice(0, 200) }));
      await q(`select outbox_fail($1,$2)`, [ev.id, String(e.message)]);
    }
  }
  return { ok, failed };
}
