import type { PoolClient } from 'pg';
import { config } from '../config';
import { q, tx } from '../db';
import { mustProvider } from '../providers';
import { nextPayoutProcessingStart } from './business_hours';

/** Screening: scoped, reason-coded, owned, review-dated holds only — never a blanket product lock (AC-10, AC-19). */
export async function screenPayout(payoutId: string) {
  await tx(async (c) => {
    const p = (await c.query(`select * from payout_requests where id=$1 for update`, [payoutId])).rows[0];
    if (!p) return;
    if (p.state === 'requested') await c.query(`select payout_transition($1,'screening','system',null,'auto_screen')`, [payoutId]);
    else if (p.state !== 'screening') return;
    const held = (await c.query(`select 1 from risk_holds where subject_type='payout' and subject_id=$1 and released_at is null`, [payoutId])).rowCount;
    if (held) return;                                              // waiting for analyst release

    const cfg = config();
    const triggers: string[] = [];
    const vel = (await c.query(`select count(*)::int n from payout_requests where user_id=$1 and requested_at > now() - interval '24 hours'`, [p.user_id])).rows[0].n;
    if (vel > cfg.RISK_PAYOUT_VELOCITY_24H) triggers.push('PAYOUT_VELOCITY');
    const nd = (await c.query(`select 1 from payout_destinations where id=$1 and created_at > now() - make_interval(mins => $2)`, [p.destination_id, cfg.RISK_NEW_DEST_WINDOW_MINUTES])).rowCount;
    if (nd && p.amount_minor >= cfg.RISK_NEW_DEST_MIN_AMOUNT_MINOR) triggers.push('NEW_DESTINATION_LARGE_AMOUNT');

    if (triggers.length) {
      const rc = (await c.query(
        `insert into risk_cases (subject_type, subject_id, category, severity, reason, next_review_at, due_at)
         values ('payout',$1,'payout_monitoring','medium',$2, now() + interval '1 day', now() + interval '1 day') returning id`,
        [payoutId, triggers.join(',')])).rows[0];
      await c.query(
        `insert into risk_holds (subject_type, subject_id, scope, reason_code, case_id, review_at)
         values ('payout',$1,'payout',$2,$3, now() + interval '1 day')`, [payoutId, triggers[0], rc.id]);
      return;
    }
    await c.query(`select payout_transition($1,'queued','system',null,'screen_passed')`, [payoutId]);
    await c.query(`select outbox_enqueue('payout.submit','payout_request',$1,$2::jsonb,$3)`, [payoutId, JSON.stringify({ payout_id: payoutId }), 'payout_submit:' + payoutId]);
  });
}

async function sendToProvider(payoutId: string, attemptNo: number) {
  const ctx = await q(`select p.*, d.destination_token from payout_requests p join payout_destinations d on d.id = p.destination_id where p.id=$1`, [payoutId]);
  const p = ctx.rows[0];
  if (!p) return;
  const provider = mustProvider(p.provider_code);
  let res;
  try {
    res = await provider.submitPayout({ idempotencyKey: p.id, payoutId: p.id, netAmountMinor: p.net_amount_minor, currency: p.currency, destinationToken: p.destination_token });
  } catch {
    res = { status: 'unknown' as const, errorClass: 'EXCEPTION' };       // an exception/timeout is UNKNOWN, not failed
  }
  await tx(async (c) => {
    if (res.status === 'accepted') {
      await c.query(`update payout_attempts set status='accepted', provider_txn_ref=$3, response_at=now() where payout_id=$1 and attempt_no=$2`, [payoutId, attemptNo, res.providerTxnRef]);
      await c.query(`update payout_requests set provider_txn_ref = coalesce(provider_txn_ref, $2) where id=$1`, [payoutId, res.providerTxnRef]);
    } else if (res.status === 'rejected') {
      await c.query(`update payout_attempts set status='rejected', error_class=$3, response_at=now() where payout_id=$1 and attempt_no=$2`, [payoutId, attemptNo, res.errorClass]);
      await c.query(`select payout_fail($1,$2,false,'provider',null,'submit_rejected')`, [payoutId, res.errorClass]);
    } else {
      await c.query(`update payout_attempts set status='unknown', error_class=$3, response_at=now() where payout_id=$1 and attempt_no=$2`, [payoutId, attemptNo, res.errorClass]);
      await c.query(`select outbox_enqueue('payout.poll','payout_request',$1,$2::jsonb,$3, now() + interval '60 seconds')`,
        [payoutId, JSON.stringify({ payout_id: payoutId }), `payout_poll:${payoutId}:${attemptNo}`]);
    }
  });
}

export async function submitPayout(payoutId: string) {
  const attemptNo = await tx(async (c) => {
    const p = (await c.query(`select * from payout_requests where id=$1 for update`, [payoutId])).rows[0];
    if (!p || p.state !== 'queued') return null;
    const held = (await c.query(`select 1 from risk_holds where subject_type='payout' and subject_id=$1 and released_at is null`, [payoutId])).rowCount;
    if (held) return null;
    const n = (await c.query(`select coalesce(max(attempt_no),0)+1 n from payout_attempts where payout_id=$1`, [payoutId])).rows[0].n;
    await c.query(`insert into payout_attempts (payout_id, attempt_no, provider_request_ref) values ($1::uuid,$2,($1::uuid)::text)`, [payoutId, n]);
    await c.query(`select payout_transition($1,'submitted','system',null,'sent_to_provider')`, [payoutId]);
    return n as number;
  });
  if (attemptNo) await sendToProvider(payoutId, attemptNo);
}

/** Provider status checks may run at any time; any resubmission uses the business-hours queue. */
export async function retrySubmitPayout(payoutId: string) {
  const attemptNo = await tx(async (c) => {
    const p = (await c.query(`select * from payout_requests where id=$1 for update`, [payoutId])).rows[0];
    if (!p || !['submitted', 'processing'].includes(p.state)) return null;
    const held = (await c.query(`select 1 from risk_holds where subject_type='payout' and subject_id=$1 and released_at is null`, [payoutId])).rowCount;
    if (held) return null;
    const attempts = Number((await c.query(`select count(*)::int n from payout_attempts where payout_id=$1`, [payoutId])).rows[0].n);
    if (attempts >= 5) return null;
    const n = attempts + 1;
    await c.query(`insert into payout_attempts (payout_id, attempt_no, provider_request_ref) values ($1::uuid,$2,($1::uuid)::text)`, [payoutId, n]);
    return n;
  });
  if (attemptNo) await sendToProvider(payoutId, attemptNo);
}

/** Timeout => unknown. Query the provider (by our stable idempotency key) BEFORE ever resending. */
export async function pollPayout(payoutId: string) {
  const p = (await q(`select * from payout_requests where id=$1`, [payoutId])).rows[0];
  if (!p || !['submitted', 'processing'].includes(p.state)) return;
  const provider = mustProvider(p.provider_code);
  const st = await provider.queryPayout(p.id);
  if (st.status === 'not_found') {
    const attempts = (await q(`select count(*)::int n from payout_attempts where payout_id=$1`, [payoutId])).rows[0].n;
    if (attempts >= 5) {
      await q(`insert into risk_cases (subject_type, subject_id, category, severity, reason) values ('payout',$1,'payout_unknown_state','high','Provider has no record after repeated sends')`, [payoutId]);
      return;
    }
    const nextWindow = nextPayoutProcessingStart();
    if (nextWindow) {
      const nextAttempt = attempts + 1;
      await q(`select outbox_enqueue('payout.retry_submit','payout_request',$1,$2::jsonb,$3,$4)`,
        [payoutId, JSON.stringify({ payout_id: payoutId }), `payout_retry_submit:${payoutId}:${nextAttempt}`, nextWindow.toISOString()]);
      return;
    }
    return retrySubmitPayout(payoutId);                         // provider resubmission stays inside working hours
  }
  const polled = st.status as 'processing' | 'paid' | 'failed';
  await tx((c) => applyProviderPayoutStatus(c, payoutId, polled, { providerTxnRef: st.providerTxnRef, failureCode: st.failureCode, evidence: 'poll' }));
  if (st.status === 'processing') {
    const n = (await q(`select count(*)::int n from payout_attempts where payout_id=$1`, [payoutId])).rows[0].n;
    await q(`select outbox_enqueue('payout.poll','payout_request',$1,$2::jsonb,$3, now() + interval '5 minutes')`,
      [payoutId, JSON.stringify({ payout_id: payoutId }), `payout_poll:${payoutId}:p${Date.now()}`]).catch(() => undefined);
    void n;
  }
}

export async function applyProviderPayoutStatus(
  c: PoolClient, payoutId: string, status: 'processing' | 'paid' | 'failed' | 'returned',
  o: { providerTxnRef?: string; settled?: boolean; failureCode?: string; evidence: string },
) {
  const p = (await c.query(`select * from payout_requests where id=$1 for update`, [payoutId])).rows[0];
  if (!p) return 'not_found';
  if (['failed', 'returned', 'cancelled'].includes(p.state)) return 'ignored_terminal';
  if (o.providerTxnRef && !p.provider_txn_ref) {
    await c.query(`update payout_requests set provider_txn_ref=$2 where id=$1`, [payoutId, o.providerTxnRef]);
  }
  if (status === 'processing') {
    if (p.state === 'submitted') await c.query(`select payout_transition($1,'processing','provider',null,$2)`, [payoutId, o.evidence]);
    return 'ok';
  }
  if (status === 'paid') {
    if (p.state === 'paid') { /* already */ }
    else if (['submitted', 'processing'].includes(p.state)) {
      await c.query(`select payout_transition($1,'paid','provider',null,$2)`, [payoutId, o.evidence]);
      await c.query(`select outbox_enqueue('notification.send','payout_request',$1,$2::jsonb,$3)`,
        [payoutId, JSON.stringify({ user_id: p.user_id, template: 'payout_paid', resource_type: 'payout_request', resource_id: payoutId }), 'notify:payout_paid:' + payoutId]);
    } else return 'ignored_state';
    const cfg = (await c.query(`select pc.settle_on_webhook from provider_configs pc where pc.provider_code=$1 and pc.country_code=$2 and pc.currency=$3`, [p.provider_code, p.market_code, p.currency])).rows[0];
    if (cfg?.settle_on_webhook && o.settled) {
      await c.query(`select payout_settle_ledger($1,$2,'provider',null,'webhook')`, [payoutId, o.evidence]);
    }
    return 'ok';
  }
  if (status === 'failed' && ['submitted', 'processing'].includes(p.state)) {
    await c.query(`select payout_fail($1,$2,false,'provider',null,'provider_failed')`, [payoutId, o.failureCode ?? 'PROVIDER_FAILED']);
    return 'ok';
  }
  if (status === 'returned' && ['paid', 'processing'].includes(p.state)) {
    await c.query(`select payout_fail($1,$2,true,'provider',null,'provider_returned')`, [payoutId, o.failureCode ?? 'PROVIDER_RETURNED']);
    return 'ok';
  }
  return 'ignored_state';
}
