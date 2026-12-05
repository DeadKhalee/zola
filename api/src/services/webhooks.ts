import { q, tx } from '../db';
import { applyProviderPayoutStatus } from './payouts';

export async function processWebhookEvent(eventId: string) {
  const ev = (await q(`select * from provider_webhook_events where id=$1`, [eventId])).rows[0];
  if (!ev || !ev.signature_valid || ['processed', 'ignored'].includes(ev.processing_state)) return;
  await q(`update provider_webhook_events set processing_state='processing' where id=$1`, [eventId]);
  try {
    const outcome = await tx((c) => dispatch(c, ev));
    await q(`update provider_webhook_events set processing_state=$2, processed_at=now(), failure_code=null where id=$1`, [eventId, outcome === 'ignored' ? 'ignored' : 'processed']);
  } catch (e: any) {
    await q(`update provider_webhook_events set processing_state='failed', failure_code=$2 where id=$1`, [eventId, String(e.message).slice(0, 120)]);
    throw e;                                              // outbox retries with backoff, then dead-letters
  }
}

async function dispatch(c: any, ev: any): Promise<'ok' | 'ignored'> {
  const d = ev.payload ?? {};
  const rid = 'webhook:' + ev.id;
  switch (ev.event_type) {
    case 'funding.settled': {
      await c.query(`select settle_campaign_funding($1,$2,$3,$4,$5,$6,$7,$8,null,$9)`,
        [ev.provider_code, d.intent_ref, d.txn_ref, d.amount_minor, d.currency, d.fee_minor ?? 0, ev.body_hash, ev.event_at, rid]);
      return 'ok';
    }
    case 'refund.settled':
      await c.query(`select settle_campaign_refund($1,$2,$3)`, [d.event_id, d.txn_ref, rid]);
      return 'ok';
    case 'payout.status':
      await applyProviderPayoutStatus(c, d.payout_id, d.status, { providerTxnRef: d.provider_txn_ref, settled: d.settled, failureCode: d.failure_code, evidence: `webhook:${ev.provider_code}:${ev.provider_event_id}` });
      return 'ok';
    case 'kyc.status': {
      const row = (await c.query(`select id, user_id, status, reviewer_id from kyc_cases where provider_code=$1 and provider_case_ref=$2 for update`, [ev.provider_code, d.case_ref])).rows[0];
      if (!row) return 'ignored';
      if (row.reviewer_id && ['approved', 'rejected'].includes(row.status)) return 'ignored';   // staff decision stands
      // provider-led, but high-risk approvals go to a human (enhanced due diligence)
      const status = d.status === 'approved' && d.risk_tier === 'high' ? 'escalated' : d.status;
      const statusChanged = row.status !== status;
      await c.query(
        `update kyc_cases set status=$2, risk_tier=coalesce($3,risk_tier), document_type=coalesce($4,document_type), name_match=coalesce($5,name_match),
                liveness_result=coalesce($6,liveness_result), expires_at=$7, decision_reason_safe=$8,
                decided_at = case when $2 in ('approved','rejected','expired') then now() else decided_at end
          where id=$1`, [row.id, status, d.risk_tier ?? null, d.document_type ?? null, d.name_match ?? null, d.liveness_result ?? null, d.expires_at ?? null, d.reason_safe ?? null]);
      if (!statusChanged) return 'ok'; // metadata may change, but repeated status keeps the inbox quiet
      const template = status === 'approved' ? 'identity_approved'
        : status === 'rejected' ? 'identity_rejected'
          : status === 'more_information' ? 'identity_more_information'
            : status === 'expired' ? 'identity_expired'
              : status === 'restricted' ? 'identity_restricted' : 'identity_in_review';
      await c.query("select outbox_enqueue('notification.send','kyc_case',$1,$2::jsonb,$3)",
        [row.id, JSON.stringify({ user_id: row.user_id, template, resource_type: 'kyc_case', resource_id: row.id }), 'notify:kyc:' + ev.id]);
      return 'ok';
    }
    case 'task.completed': {
      const s = (await c.query(`select id from task_submissions where assignment_id=$1`, [d.assignment_id])).rows[0];
      if (!s) throw new Error('SUBMISSION_NOT_FOUND_YET');   // retried by outbox: callback may beat the user's submission
      await c.query(`select decide_submission($1,$2,$3,$4,$5,null,'provider',null,$6)`,
        [s.id, d.passed ? 'verified' : 'rejected', ev.provider_code, d.ref ?? null, d.passed ? 'PROVIDER_CONFIRMED' : 'PROVIDER_REJECTED', rid]);
      return 'ok';
    }
    case 'membership.payment.settled': {
      const settlement = (await c.query(`select settle_membership_payment($1,$2,$3,$4,$5,$6,$7,$8) as outcome`,
        [ev.provider_code, d.txn_ref, d.payment_id, d.amount_minor, d.currency, d.tax_minor ?? 0, d.fee_minor ?? 0, rid])).rows[0];
      const pendingTemplate = settlement?.outcome === 'membership_pending_approval' ? 'membership_approval_pending'
        : settlement?.outcome === 'upgrade_pending_approval' ? 'membership_upgrade_approval_pending' : null;
      if (pendingTemplate) {
        const payment = (await c.query(
          `select m.user_id from membership_payments pay join memberships m on m.id=pay.membership_id where pay.id=$1`,
          [d.payment_id],
        )).rows[0];
        if (payment) {
          await c.query("select outbox_enqueue('notification.send','membership',$1,$2::jsonb,$3)",
            [d.payment_id, JSON.stringify({ user_id: payment.user_id, template: pendingTemplate, resource_type: 'membership_payment', resource_id: d.payment_id }), 'notify:' + pendingTemplate + ':' + d.payment_id]);
        }
      }
      return 'ok';
    }
    default:
      return 'ignored';
  }
}
