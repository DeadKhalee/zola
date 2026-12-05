import { createHash } from 'crypto';
import { Request, RequestHandler, Router } from 'express';
import type { PoolClient } from 'pg';
import { z, ZodTypeAny } from 'zod';
import { q, tx } from '../db';
import { AppError } from '../errors';
import { canonicalJson, sha256 } from '../lib/crypto';
import { decryptIdentityNumber } from '../lib/identity_encryption';
import { decodeCursor, encodeCursor, h, pageSize } from '../lib/http';
import { requireAuth, requireRoles } from '../middleware/auth';
import { audit } from '../services/audit';

export const admin = Router();

const ROLES = {
  market: ['market_approver', 'super_admin'],
  compliance: ['compliance_officer'],
  finance: ['finance_operator'],
  kyc: ['kyc_analyst', 'compliance_officer'],
  campaign: ['campaign_reviewer', 'compliance_officer'],
  risk: ['kyc_analyst', 'compliance_officer'],
  support: ['support_agent', 'kyc_analyst', 'compliance_officer', 'finance_operator', 'super_admin'],
  audit: ['auditor', 'compliance_officer', 'super_admin'],
  readAll: ['market_approver', 'compliance_officer', 'finance_operator', 'auditor', 'super_admin', 'kyc_analyst', 'campaign_reviewer', 'support_agent'],
  super: ['super_admin'],
};

interface Ctx { c: PoolClient; req: Request; actor: string; role: string }
interface Outcome { resourceId?: string | null; before?: unknown; after?: unknown; result: any; approvalRef?: string }

const reason = z.string().trim().min(3).max(500);

/**
 * Privileged mutation: role-checked (fresh from DB), MFA-checked, reason required, executed in ONE transaction
 * together with its tamper-evident audit record (no audit => no change).
 */
function act<S extends ZodTypeAny>(
  o: { roles: string[]; action: string; resourceType: string; schema: S; status?: number },
  fn: (ctx: Ctx, body: z.infer<S>) => Promise<Outcome>,
): RequestHandler[] {
  // Super admins may perform any staff action; MFA, reason validation, transaction, and audit still apply.
  return [requireAuth, requireRoles(...o.roles, ...ROLES.super), h(async (req, res) => {
    const body = o.schema.parse(req.body ?? {});
    const role = req.staff!.roles.find((r) => o.roles.includes(r)) ?? req.staff!.roles[0];
    const out = await tx(async (c) => {
      const r = await fn({ c, req, actor: req.auth!.userId, role }, body);
      await audit(c, { actor: req.auth!.userId, role, action: o.action, resourceType: o.resourceType, resourceId: r.resourceId ?? null,
        before: r.before, after: r.after, reason: (body as any).reason ?? null, approvalRef: r.approvalRef ?? null, requestId: req.id });
      return r.result;
    });
    if (o.status) res.status(o.status);
    return out;
  })];
}
// Super admins can inspect every admin area; mutations still use the audited action pipeline.
const read = (roles: string[], fn: (req: Request) => Promise<any>): RequestHandler[] =>
  [requireAuth, requireRoles(...roles, ...ROLES.super), h((req) => fn(req))];
const uuid = (v: unknown) => z.string().uuid().parse(v);

admin.get('/me', ...read(ROLES.readAll.concat('auditor'), async (req) => ({ user_id: req.auth!.userId, roles: req.staff!.roles })));

// ============================================================ markets (dual control + checklist)
admin.get('/markets', ...read(ROLES.readAll, async (req) => {
  const term = String(req.query.q ?? '').toLowerCase();
  const r = await q(`select c.code, c.name, c.region, m.version, coalesce(m.state,'not_ready') state, m.registration_enabled, m.tasks_enabled, m.reward_posting_enabled,
         m.membership_enabled, m.advertiser_funding_enabled, m.payout_enabled, m.fx_enabled, m.payout_currency, m.provider_config_id, m.legal_review_ref, m.approval_ticket, m.effective_from
       from countries c left join lateral market_current(c.code) m on true
      where ($1 = '' or lower(c.name) like '%' || $1 || '%' or c.code ilike $1) order by (m.version is null), c.name limit 300`, [term]);
  return r.rows;
}));

const changesSchema = z.object({
  state: z.enum(['not_ready', 'review', 'approved', 'suspended', 'retired']).optional(),
  registration_enabled: z.boolean().optional(), tasks_enabled: z.boolean().optional(), reward_posting_enabled: z.boolean().optional(),
  membership_enabled: z.boolean().optional(), advertiser_funding_enabled: z.boolean().optional(), payout_enabled: z.boolean().optional(),
  fx_enabled: z.boolean().optional(), payout_currency: z.string().length(3).optional(), provider_config_id: z.string().uuid().optional(),
  legal_review_ref: z.string().min(2).max(200).optional(), approval_ticket: z.string().min(2).max(200).optional(),
}).strict();

admin.post('/markets/:code/changes', ...act({ roles: ROLES.market, action: 'market.change.propose', resourceType: 'market', status: 201,
  schema: z.object({ changes: changesSchema, reason }) }, async ({ c, actor, req }, b) => {
  const code = z.string().length(2).parse(req.params.code).toUpperCase();
  const id = (await c.query(`select market_propose_change($1,$2::jsonb,$3,$4) id`, [code, JSON.stringify(b.changes), actor, b.reason])).rows[0].id;
  return { resourceId: id, after: b.changes, result: { request_id: id, status: 'proposed', next: 'Compliance and finance must each confirm, then a different market approver approves.' } };
}));

admin.post('/market-changes/:id/confirm', ...act({ roles: [...ROLES.compliance, ...ROLES.finance], action: 'market.change.confirm', resourceType: 'market_change',
  schema: z.object({ confirm_role: z.enum(['compliance', 'finance']), evidence_ref: z.string().min(2).max(300), reason }) }, async ({ c, actor, role, req }, b) => {
  const need = b.confirm_role === 'compliance' ? 'compliance_officer' : 'finance_operator';
  if (role !== need && !req.staff!.roles.includes(need)) throw new AppError('FORBIDDEN', 403, 'You do not have permission for this action.');
  await c.query(`select market_confirm_change($1,$2,$3,$4)`, [uuid(req.params.id), b.confirm_role, actor, b.evidence_ref]);
  return { resourceId: req.params.id, after: { confirm_role: b.confirm_role, evidence_ref: b.evidence_ref }, result: { confirmed: b.confirm_role } };
}));

admin.post('/market-changes/:id/approve', ...act({ roles: ROLES.market, action: 'market.change.approve', resourceType: 'market_change', schema: z.object({ reason }) },
  async ({ c, actor, req }) => {
    const before = (await c.query(`select * from market_change_requests where id=$1`, [uuid(req.params.id)])).rows[0];
    const v = (await c.query(`select market_approve_change($1,$2) v`, [req.params.id, actor])).rows[0].v;
    return { resourceId: req.params.id, before: before?.changes, after: { version: v }, result: { version: v, status: 'approved' } };
  }));

admin.get('/market-changes', ...read(ROLES.readAll, async (req) => (await q(
  `select r.id, r.country_code, r.changes, r.reason, r.status, r.proposed_by, r.approved_by, r.created_at,
          (select array_agg(confirm_role) from market_change_confirmations x where x.request_id = r.id) confirmations
     from market_change_requests r where ($1::text is null or r.status = $1) order by r.created_at desc limit 100`, [req.query.status ?? null])).rows));

admin.get('/provider-configs', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async () => (await q(
  `select p.id, p.provider_code, p.country_code, p.currency, cur.minor_exponent, p.status, p.payout_min_minor,
          p.payout_fee_flat_minor, p.payout_fee_bps, p.payout_timing_text, p.disclosure_version,
          p.settle_on_webhook, p.evidence_ref, p.created_at, p.updated_at
     from provider_configs p join currencies cur on cur.code=p.currency
     order by p.country_code, p.currency, p.provider_code`)).rows));admin.post('/provider-configs', ...act({ roles: ROLES.finance, action: 'provider_config.create', resourceType: 'provider_config', status: 201,
  schema: z.object({ provider_code: z.string().min(2).max(40), country_code: z.string().length(2).transform((s) => s.toUpperCase()), currency: z.string().length(3),
    payout_min_minor: z.number().int().nonnegative(), payout_fee_flat_minor: z.number().int().nonnegative().default(0), payout_fee_bps: z.number().int().min(0).max(10000).default(0),
    payout_timing_text: z.string().min(3).max(200), settle_on_webhook: z.boolean().default(false), evidence_ref: z.string().min(2).max(300), reason }) },
  async ({ c }, b) => {
    const r = (await c.query(`insert into provider_configs (provider_code, country_code, currency, payout_min_minor, payout_fee_flat_minor, payout_fee_bps, payout_timing_text, settle_on_webhook, evidence_ref)
      values ($1,$2,$3,$4,$5,$6,$7,$8,$9) returning id`, [b.provider_code, b.country_code, b.currency, b.payout_min_minor, b.payout_fee_flat_minor, b.payout_fee_bps, b.payout_timing_text, b.settle_on_webhook, b.evidence_ref])).rows[0];
    return { resourceId: r.id, after: b, result: { id: r.id } };
  }));

// ============================================================ KYC
admin.get('/kyc/cases', ...read(ROLES.kyc, async (req) => (await q(
  `select id, user_id, country_code, provider_code, status, risk_tier, document_type, name_match, liveness_result, opened_at, reviewer_id, next_review_at from kyc_cases
    where ($1::text is null or status = $1) order by opened_at limit 100`, [req.query.status ?? null])).rows));

admin.get('/kyc/cases/:id', ...read(ROLES.kyc, async (req) => {
  const id = uuid(req.params.id);
  const k = (await q(`select * from kyc_cases where id=$1`, [id])).rows[0];
  if (!k) throw new AppError('NOT_FOUND', 404, 'Not found.');
  const docs = (await q(`select id, document_type, issuing_country, expires_at, uploaded_at from kyc_documents where case_id=$1`, [id])).rows;
  // identity-evidence access is itself audited (sensitive read)
  await audit({ query: (t: string, p?: any[]) => q(t, p) } as any, { actor: req.auth!.userId, role: req.staff!.roles[0], action: 'kyc.case.view', resourceType: 'kyc_case', resourceId: id, requestId: req.id });
  const participant = (await q(
    `select legal_first_name, legal_last_name, date_of_birth, phone_e164 from profiles where user_id=$1`,
    [k.user_id],
  )).rows[0] ?? null;
  const intake = (await q(
    `select country_code, address_line1, address_line2, city, region, postal_code, phone_e164,
            document_type, document_number_ciphertext, document_number_iv, document_number_auth_tag,
            document_number_last4, submitted_at
       from kyc_identity_intake where case_id=$1`,
    [id],
  )).rows[0];
  const identitySubmission = intake ? {
    country_code: intake.country_code,
    address_line1: intake.address_line1,
    address_line2: intake.address_line2,
    city: intake.city,
    region: intake.region,
    postal_code: intake.postal_code,
    phone_e164: intake.phone_e164,
    document_type: intake.document_type,
    document_number: intake.document_number_ciphertext
      ? decryptIdentityNumber(
          { ciphertext: intake.document_number_ciphertext, iv: intake.document_number_iv, auth_tag: intake.document_number_auth_tag },
          [k.user_id, id, k.country_code].join(':'),
        )
      : null,
    submitted_at: intake.submitted_at,
  } : null;
  return { case: k, documents: docs, participant, identity_submission: identitySubmission };
}));

admin.post('/kyc/cases/:id/decision', ...act({ roles: ROLES.kyc, action: 'kyc.decision', resourceType: 'kyc_case',
  schema: z.object({ decision: z.enum(['approved', 'rejected', 'more_information', 'restricted']), decision_code: z.string().max(60).default('MANUAL'),
    safe_reason: z.string().max(300).optional(), valid_months: z.number().int().min(1).max(60).default(24), reason }) },
  async ({ c, actor, req }, b) => {
    const id = uuid(req.params.id);
    const k = (await c.query(`select * from kyc_cases where id=$1 for update`, [id])).rows[0];
    if (!k) throw new AppError('NOT_FOUND', 404, 'Not found.');
    if (['approved', 'rejected', 'restricted'].includes(k.status)) throw new AppError('INVALID_STATE', 409, 'This identity case already has a final decision.');
    let status: string = b.decision;
    let reviewer = k.reviewer_id, second = k.second_reviewer_id;
    if (b.decision === 'approved' && k.risk_tier === 'high') {
      // high-risk approvals need two distinct reviewers (AC-19 / 6.3)
      if (!reviewer) { reviewer = actor; status = 'escalated'; }
      else if (reviewer === actor) throw new AppError('DUAL_CONTROL_REQUIRED', 409, 'A different authorised person must approve this.');
      else { second = actor; status = 'approved'; }
    } else reviewer = actor;
    await c.query(
      `update kyc_cases set status=$2, reviewer_id=$3, second_reviewer_id=$4, decision_code=$5, decision_reason_safe=$6,
              decided_at = case when $2 in ('approved','rejected') then now() else decided_at end,
              expires_at = case when $2='approved' then now() + make_interval(months => $7) else expires_at end,
              next_review_at = case when $2='approved' then now() + make_interval(months => $7) else next_review_at end where id=$1`,
      [id, status, reviewer, second, b.decision_code, b.safe_reason ?? null, b.valid_months]);
    if (['approved', 'rejected', 'restricted'].includes(status) && k.provider_code === 'manual_review') {
      await c.query(`delete from kyc_identity_intake where case_id=$1`, [id]);
    }
    if (status !== k.status) {
      const template = status === 'approved' ? 'identity_approved'
        : status === 'rejected' ? 'identity_rejected'
          : status === 'more_information' ? 'identity_more_information'
            : status === 'restricted' ? 'identity_restricted' : 'identity_in_review';
      await c.query("select outbox_enqueue('notification.send','kyc_case',$1,$2::jsonb,$3)",
        [id, JSON.stringify({ user_id: k.user_id, template, resource_type: 'kyc_case', resource_id: id }), 'notify:identity:staff:' + id + ':' + req.id]);
    }
    return { resourceId: id, before: { status: k.status }, after: { status }, result: { status } };
  }));

// ============================================================ advertisers + campaigns
admin.get('/advertisers', ...read(ROLES.campaign, async (req) => (await q(
  `select id, legal_name, trading_name, registration_country, registration_number, status, risk_tier, created_at from advertisers where ($1::text is null or status=$1) order by created_at limit 100`, [req.query.status ?? null])).rows));

admin.post('/advertisers/:id/decision', ...act({ roles: ROLES.campaign, action: 'advertiser.decision', resourceType: 'advertiser',
  schema: z.object({ decision: z.enum(['approved', 'rejected', 'more_information', 'suspended']), reason }) }, async ({ c, actor, req }, b) => {
  const id = uuid(req.params.id);
  const before = (await c.query(`select status from advertisers where id=$1 for update`, [id])).rows[0];
  if (!before) throw new AppError('NOT_FOUND', 404, 'Not found.');
  await c.query(`update advertisers set status=$2, reviewer_id=$3, reviewed_at=now() where id=$1`, [id, b.decision, actor]);
  return { resourceId: id, before, after: { status: b.decision }, result: { status: b.decision } };
}));

admin.get('/campaign-versions', ...read(ROLES.campaign, async (req) => (await q(
  `select v.id, v.campaign_id, v.version, v.country_code, v.task_type, v.title, v.reward_currency, v.reward_amount_minor, v.fee_minor, v.advertiser_charge_minor, v.max_outcomes,
          v.moderation_status, v.created_by, a.legal_name
     from campaign_versions v join campaigns c on c.id = v.campaign_id join advertisers a on a.id = c.advertiser_id
    where ($1::text is null or v.moderation_status=$1) order by v.created_at limit 100`, [req.query.status ?? 'submitted'])).rows));

admin.post('/campaign-versions/:id/review', ...act({ roles: ROLES.campaign, action: 'campaign.version.review', resourceType: 'campaign_version',
  schema: z.object({ decision: z.enum(['approved', 'rejected']), reason }) }, async ({ c, actor, req }, b) => {
  const id = uuid(req.params.id);
  const v = (await c.query(`select * from campaign_versions where id=$1 for update`, [id])).rows[0];
  if (!v) throw new AppError('NOT_FOUND', 404, 'Not found.');
  if (v.moderation_status !== 'submitted') throw new AppError('INVALID_STATE', 409, 'This version is not awaiting review.');
  if (v.created_by === actor) throw new AppError('DUAL_CONTROL_REQUIRED', 409, 'A different authorised person must approve this.');
  if (b.decision === 'approved') {
    const hash = sha256(canonicalJson({ t: v.task_type, title: v.title, ins: v.instructions, crit: v.criteria_json, r: v.reward_amount_minor, f: v.fee_minor, cur: v.reward_currency, max: v.max_outcomes, tl: v.time_limit_minutes, tv: v.terms_version, pv: v.privacy_notice_version }));
    await c.query(`update campaign_versions set moderation_status='approved', approved_by=$2, approved_at=now(), content_hash=$3 where id=$1`, [id, actor, hash]);
    await c.query(`update campaigns set state='approved', current_version_id=$2, approved_by=$3 where id=$1 and state in ('in_review','draft','approved','paused')`, [v.campaign_id, id, actor]);
  } else {
    await c.query(`update campaign_versions set moderation_status='rejected' where id=$1`, [id]);
    await c.query(`update campaigns set state='rejected' where id=$1 and state='in_review'`, [v.campaign_id]);
  }
  return { resourceId: id, before: { status: v.moderation_status }, after: { status: b.decision }, result: { status: b.decision } };
}));

admin.post('/campaigns/:id/publish', ...act({ roles: ROLES.campaign, action: 'campaign.publish', resourceType: 'campaign', schema: z.object({ reason }) }, async ({ c, req }) => {
  const id = uuid(req.params.id);
  const camp = (await c.query(`select * from campaigns where id=$1 for update`, [id])).rows[0];
  if (!camp) throw new AppError('NOT_FOUND', 404, 'Not found.');
  if (!camp.current_version_id || !['approved', 'paused'].includes(camp.state)) throw new AppError('INVALID_STATE', 409, 'The campaign needs an approved version first.');
  const adv = (await c.query(`select status from advertisers where id=$1`, [camp.advertiser_id])).rows[0];
  if (adv.status !== 'approved') throw new AppError('ADVERTISER_NOT_APPROVED', 409, 'This advertiser is not approved.');
  const v = (await c.query(`select * from campaign_versions where id=$1`, [camp.current_version_id])).rows[0];
  const ok = (await c.query(`select market_capability($1,'tasks') t, market_capability($1,'reward_posting') r`, [camp.country_code])).rows[0];
  if (!ok.t || !ok.r) throw new AppError('MARKET_TASKS_DISABLED', 403, 'Tasks are not currently available for this country.');
  const avail = (await c.query(`select campaign_available_minor($1,$2) a`, [id, v.reward_currency])).rows[0].a;
  if (avail < v.advertiser_charge_minor) throw new AppError('BUDGET_EXHAUSTED', 409, 'Settled funding is required before publishing.');
  await c.query(`update campaigns set state='active', paused_reason=null, starts_at=coalesce(starts_at, now()) where id=$1`, [id]);
  return { resourceId: id, before: { state: camp.state }, after: { state: 'active' }, result: { state: 'active', available_minor: avail } };
}));

admin.post('/campaigns/:id/pause', ...act({ roles: [...ROLES.campaign, ...ROLES.risk], action: 'campaign.pause', resourceType: 'campaign', schema: z.object({ reason }) }, async ({ c, req }, b) => {
  const id = uuid(req.params.id);
  const r = await c.query(`update campaigns set state='paused', paused_reason=$2 where id=$1 and state in ('active','approved') returning id`, [id, b.reason]);
  if (!r.rowCount) throw new AppError('INVALID_STATE', 409, 'This campaign cannot be paused.');
  return { resourceId: id, after: { state: 'paused' }, result: { state: 'paused' } };
}));

// ============================================================ task submissions (manual review)
admin.get('/submissions', ...read(ROLES.campaign, async (req) => {
  const status = z.enum(['submitted', 'verification_pending', 'needs_review', 'verified', 'rejected'])
    .default('needs_review').parse(req.query.status);
  return (await q(
    `select s.id, s.assignment_id, s.status, s.reason_code, s.submitted_at,
            a.campaign_id, a.country_code, a.reward_amount_minor, a.reward_currency, cur.minor_exponent as reward_currency_exponent,
            v.title, v.task_type, adv.legal_name as advertiser
       from task_submissions s
       join task_assignments a on a.id = s.assignment_id
       join campaigns c on c.id = a.campaign_id
       join campaign_versions v on v.id = a.version_id
       join currencies cur on cur.code = a.reward_currency
       join advertisers adv on adv.id = c.advertiser_id
      where s.status = $1
      order by s.submitted_at asc limit 100`, [status])).rows;
}));

admin.get('/submissions/:id', ...read(ROLES.campaign, async (req) => {
  const id = uuid(req.params.id);
  const r = (await q(
    `select s.id, s.assignment_id, s.user_id, s.submitted_at, s.evidence_refs, s.evidence_hash,
            s.client_build, s.status, s.verifier_code, s.verifier_ref, s.verification_rule_version,
            s.reason_code, s.decided_at, s.reviewer_id,
            a.campaign_id, a.country_code, a.status as assignment_status, a.assigned_at,
            a.reward_amount_minor, a.reward_currency, cur.minor_exponent as reward_currency_exponent,
            v.title, v.task_type, v.instructions, v.criteria_json,
            adv.legal_name as advertiser
       from task_submissions s
       join task_assignments a on a.id = s.assignment_id
       join campaigns c on c.id = a.campaign_id
       join campaign_versions v on v.id = a.version_id
       join currencies cur on cur.code = a.reward_currency
       join advertisers adv on adv.id = c.advertiser_id
      where s.id = $1`, [id])).rows[0];
  if (!r) throw new AppError('NOT_FOUND', 404, 'Not found.');
  // Evidence can contain participant data; viewing it is a privileged, audited read.
  await audit({ query: (t: string, p?: any[]) => q(t, p) } as any, {
    actor: req.auth!.userId, role: req.staff!.roles.find((role) => ROLES.campaign.includes(role)) ?? req.staff!.roles[0],
    action: 'submission.evidence.view', resourceType: 'task_submission', resourceId: id, requestId: req.id,
  });
  return r;
}));

admin.post('/submissions/:id/decision', ...act({ roles: ROLES.campaign, action: 'submission.decision', resourceType: 'task_submission',
  schema: z.object({ decision: z.enum(['verified', 'rejected']), reason }) }, async ({ c, actor, req }, b) => {
  const id = uuid(req.params.id);
  const before = (await c.query(
    `select s.status, s.verifier_code, s.reason_code, v.task_type
       from task_submissions s
       join task_assignments a on a.id = s.assignment_id
       join campaign_versions v on v.id = a.version_id
      where s.id = $1
      for update of s`, [id])).rows[0];
  if (!before) throw new AppError('NOT_FOUND', 404, 'Not found.');
  if (before.status !== 'needs_review' || before.task_type !== 'manual_review' || before.verifier_code !== 'manual_queue' || before.reason_code !== 'MANUAL_REVIEW_REQUIRED') {
    throw new AppError('INVALID_STATE', 409, 'Only submissions routed to manual review can be decided here.');
  }
  const r = (await c.query(`select * from decide_submission($1,$2,'manual_review',$3,$4,null,'staff',$5,$6)`, [id, b.decision, actor, b.reason.slice(0, 60), actor, req.id])).rows[0];
  return { resourceId: id, before, after: { status: r.status }, result: { status: r.status, reason_code: r.reason_code } };
}));

// ============================================================ payouts / risk
admin.get('/payouts', ...read([...ROLES.finance, ...ROLES.compliance, 'support_agent'], async (req) => (await q(
  `select id, user_id, market_code, provider_code, amount_minor, fee_minor, currency, state, requested_at, paid_at, settled_at, failure_code_safe, provider_txn_ref
     from payout_requests where ($1::text is null or state = $1) order by requested_at desc limit 100`, [req.query.state ?? null])).rows));

admin.post('/payouts/:id/release-hold', ...act({ roles: [...ROLES.finance, ...ROLES.compliance], action: 'payout.hold.release', resourceType: 'payout', schema: z.object({ reason }) }, async ({ c, actor, req }, b) => {
  const id = uuid(req.params.id);
  const hold = (await c.query(`select * from risk_holds where subject_type='payout' and subject_id=$1 and released_at is null for update`, [id])).rows[0];
  if (!hold) throw new AppError('NOT_FOUND', 404, 'No active hold on this payout.');
  if (hold.imposed_by && hold.imposed_by === actor) throw new AppError('DUAL_CONTROL_REQUIRED', 409, 'A different authorised person must approve this.');
  await c.query(`update risk_holds set released_by=$2, released_at=now(), release_reason=$3 where id=$1`, [hold.id, actor, b.reason]);
  await c.query(`update risk_cases set state='closed', closed_at=now(), decision_code='RELEASED', second_approver_id = case when owner_id is distinct from $2 then $2 end where id=$1`, [hold.case_id, actor]);
  await c.query(`select payout_transition($1,'queued','staff',$2,'hold_released')`, [id, actor]);
  await c.query(`select outbox_enqueue('payout.submit','payout_request',$1,$2::jsonb,$3)`, [id, JSON.stringify({ payout_id: id }), `payout_submit:${id}:released`]);
  return { resourceId: id, before: { hold: hold.reason_code }, after: { released: true }, result: { state: 'queued' } };
}));

admin.post('/payouts/:id/cancel', ...act({ roles: ROLES.finance, action: 'payout.cancel', resourceType: 'payout', schema: z.object({ reason }) }, async ({ c, actor, req }, b) => {
  const id = uuid(req.params.id);
  const r = (await c.query(`select * from payout_cancel($1,'staff',$2,$3,$4)`, [id, actor, b.reason, req.id])).rows[0];
  return { resourceId: id, after: { state: r.state }, result: { state: r.state } };
}));

admin.get('/risk/cases', ...read(ROLES.risk, async (req) => (await q(`select * from risk_cases where ($1::text is null or state=$1) order by opened_at desc limit 100`, [req.query.state ?? 'open'])).rows));

admin.post('/risk/cases', ...act({ roles: ROLES.risk, action: 'risk.case.open', resourceType: 'risk_case', status: 201,
  schema: z.object({ subject_type: z.enum(['user', 'advertiser', 'campaign', 'payout', 'provider']), subject_id: z.string().uuid(), category: z.string().max(60), severity: z.enum(['low', 'medium', 'high', 'critical']), reason }) },
  async ({ c, actor }, b) => {
    const r = (await c.query(`insert into risk_cases (subject_type, subject_id, category, severity, reason, owner_id, due_at, next_review_at) values ($1,$2,$3,$4,$5,$6, now() + interval '2 days', now() + interval '2 days') returning id`,
      [b.subject_type, b.subject_id, b.category, b.severity, b.reason, actor])).rows[0];
    return { resourceId: r.id, after: b, result: { id: r.id } };
  }));

// Scoped, reason-coded hold with owner and review date (never a blanket lock)
admin.post('/risk/holds', ...act({ roles: ROLES.risk, action: 'risk.hold.impose', resourceType: 'risk_hold', status: 201,
  schema: z.object({ case_id: z.string().uuid(), subject_type: z.enum(['user', 'advertiser', 'campaign', 'payout']), subject_id: z.string().uuid(),
    scope: z.enum(['tasks', 'payout', 'membership', 'reward', 'all', 'funding']), reason_code: z.string().max(60), review_in_days: z.number().int().min(1).max(30).default(7), reason }) },
  async ({ c, actor }, b) => {
    const r = (await c.query(`insert into risk_holds (subject_type, subject_id, scope, reason_code, case_id, imposed_by, review_at) values ($1,$2,$3,$4,$5,$6, now() + make_interval(days => $7)) returning id, review_at`,
      [b.subject_type, b.subject_id, b.scope, b.reason_code, b.case_id, actor, b.review_in_days])).rows[0];
    return { resourceId: r.id, after: { scope: b.scope, reason_code: b.reason_code }, result: r };
  }));

admin.post('/risk/holds/:id/release', ...act({ roles: ROLES.risk, action: 'risk.hold.release', resourceType: 'risk_hold', schema: z.object({ reason }) }, async ({ c, actor, req }, b) => {
  const id = uuid(req.params.id);
  const hold = (await c.query(`select h.*, rc.severity from risk_holds h join risk_cases rc on rc.id = h.case_id where h.id=$1 and h.released_at is null for update of h`, [id])).rows[0];
  if (!hold) throw new AppError('NOT_FOUND', 404, 'Not found.');
  if (['high', 'critical'].includes(hold.severity) && hold.imposed_by === actor) throw new AppError('DUAL_CONTROL_REQUIRED', 409, 'A different authorised person must approve this.');
  await c.query(`update risk_holds set released_by=$2, released_at=now(), release_reason=$3 where id=$1`, [id, actor, b.reason]);
  return { resourceId: id, after: { released: true }, result: { released: true } };
}));

// ============================================================ finance: adjustments, refunds, FX, reconciliation, ledger
const lineSchema = z.object({ account_id: z.string().uuid(), debit: z.number().int().nonnegative().default(0), credit: z.number().int().nonnegative().default(0) });

admin.post('/adjustments', ...act({ roles: ROLES.finance, action: 'adjustment.propose', resourceType: 'manual_adjustment', status: 201,
  schema: z.object({ currency: z.string().length(3), lines: z.array(lineSchema).min(2), reason_code: z.string().max(60), evidence_ref: z.string().min(2).max(300), exception_id: z.string().uuid().optional(), reason }) },
  async ({ c, actor }, b) => {
    const id = (await c.query(`select adjustment_propose($1,$2::jsonb,$3,$4,$5,$6,$7) id`, [b.currency, JSON.stringify(b.lines), b.reason_code, b.reason, b.evidence_ref, b.exception_id ?? null, actor])).rows[0].id;
    return { resourceId: id, after: b, result: { id, state: 'proposed' } };
  }));
admin.post('/adjustments/:id/approve', ...act({ roles: ROLES.finance, action: 'adjustment.approve', resourceType: 'manual_adjustment', schema: z.object({ reason }) }, async ({ c, actor, req }) => {
  const j = (await c.query(`select adjustment_approve($1,$2,$3) j`, [uuid(req.params.id), actor, req.id])).rows[0].j;
  return { resourceId: req.params.id, after: { journal_id: j }, approvalRef: j, result: { journal_id: j } };
}));
admin.get('/adjustments', ...read([...ROLES.finance, ...ROLES.audit], async () => (await q(`select id, currency, reason_code, state, proposed_by, approved_by, journal_id, created_at from manual_adjustments order by created_at desc limit 100`)).rows));

admin.get('/refunds', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async (req) => (await q(
  `select e.id, e.campaign_id, a.legal_name as advertiser, e.provider_code, e.amount_minor, e.currency, cur.minor_exponent,
          e.status, e.requested_by, e.approved_by, e.provider_txn_ref, e.created_at
     from campaign_funding_events e join campaigns c on c.id=e.campaign_id join advertisers a on a.id=c.advertiser_id
     join currencies cur on cur.code=e.currency
    where e.kind='refund' and ($1::text is null or e.status=$1) order by e.created_at desc limit 100`, [req.query.status ?? null])).rows));admin.post('/refunds', ...act({ roles: ROLES.finance, action: 'refund.request', resourceType: 'campaign_funding_event', status: 201,
  schema: z.object({ campaign_id: z.string().uuid(), amount_minor: z.number().int().positive(), currency: z.string().length(3), provider_code: z.string().default('mock'), idempotency_key: z.string().min(8).max(100), reason }) },
  async ({ c, actor }, b) => {
    const e = (await c.query(`select * from request_campaign_refund($1,$2,$3,$4,$5,$6)`, [b.campaign_id, b.amount_minor, b.currency, b.provider_code, b.idempotency_key, actor])).rows[0];
    return { resourceId: e.id, after: { amount_minor: b.amount_minor }, result: { id: e.id, status: e.status } };
  }));
admin.post('/refunds/:id/approve', ...act({ roles: ROLES.finance, action: 'refund.approve', resourceType: 'campaign_funding_event', schema: z.object({ reason }) }, async ({ c, actor, req }) => {
  await c.query(`select approve_campaign_refund($1,$2)`, [uuid(req.params.id), actor]);
  return { resourceId: req.params.id, after: { approved: true }, result: { approved: true } };
}));
admin.post('/refunds/:id/settle', ...act({ roles: ROLES.finance, action: 'refund.settle', resourceType: 'campaign_funding_event', schema: z.object({ provider_txn_ref: z.string().min(3).max(100), reason }) }, async ({ c, req }, b) => {
  const s = (await c.query(`select settle_campaign_refund($1,$2,$3) s`, [uuid(req.params.id), b.provider_txn_ref, req.id])).rows[0].s;
  return { resourceId: req.params.id, after: { status: s }, result: { status: s } };
}));

admin.get('/fx-trades', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async () => (await q(
  `select t.id, t.provider_code, t.provider_trade_ref, t.quote_ref, t.source_amount_minor, t.source_currency,
          src.minor_exponent as source_minor_exponent, t.target_amount_minor, t.target_currency,
          dst.minor_exponent as target_minor_exponent, t.actual_rate_numeric, t.fee_minor, t.fee_currency,
          fee_cur.minor_exponent as fee_minor_exponent, t.executed_at, t.settled_at, t.direction, t.status, t.evidence_ref, t.created_at
     from fx_trades t join currencies src on src.code=t.source_currency join currencies dst on dst.code=t.target_currency
     left join currencies fee_cur on fee_cur.code=t.fee_currency
     order by t.executed_at desc limit 100`)).rows));admin.post('/fx-trades', ...act({ roles: ROLES.finance, action: 'fx.trade.record', resourceType: 'fx_trade', status: 201,
  schema: z.object({ provider_code: z.string(), provider_trade_ref: z.string(), quote_ref: z.string().optional(), source_amount_minor: z.number().int().positive(), source_currency: z.string().length(3),
    target_amount_minor: z.number().int().positive(), target_currency: z.string().length(3), actual_rate: z.string().regex(/^\d+(\.\d+)?$/), fee_minor: z.number().int().nonnegative().default(0),
    fee_currency: z.string().length(3).optional(), executed_at: z.string().datetime(), direction: z.string().max(40), evidence_ref: z.string().min(2).max(300), reason }) },
  async ({ c }, b) => {
    // Only provider-executed trades with evidence are recorded: no manually typed rates, no spreads invented here.
    const id = (await c.query(`select record_fx_trade($1,$2,$3,$4,$5,$6,$7,$8::numeric,$9,$10,$11,$12,$13) id`, [b.provider_code, b.provider_trade_ref, b.quote_ref ?? null, b.source_amount_minor, b.source_currency,
      b.target_amount_minor, b.target_currency, b.actual_rate, b.fee_minor, b.fee_currency ?? null, b.executed_at, b.direction, b.evidence_ref])).rows[0].id;
    return { resourceId: id, after: b, result: { id } };
  }));

const reconItem = z.object({ provider_line_ref: z.string().min(1).max(120), direction: z.enum(['in', 'out', 'fee', 'refund']), amount_minor: z.number().int().nonnegative(), fee_minor: z.number().int().nonnegative().default(0), currency: z.string().length(3), settlement_at: z.string().datetime().optional() });

admin.post('/reconciliation/runs', ...act({ roles: ROLES.finance, action: 'recon.run.import', resourceType: 'reconciliation_run', status: 201,
  schema: z.object({ provider_code: z.string(), account_ref: z.string(), currency: z.string().length(3), period_start: z.string().datetime(), period_end: z.string().datetime(),
    opening_minor: z.number().int(), closing_minor: z.number().int(), items: z.array(reconItem).min(1).max(20000), reason }) }, async ({ c, actor }, b) => {
  const fileHash = createHash('sha256').update(canonicalJson(b.items)).digest('hex');
  const run = (await c.query(`insert into reconciliation_runs (provider_code, account_ref, currency, period_start, period_end, opening_minor, closing_minor, source_file_hash, imported_by)
      values ($1,$2,$3,$4,$5,$6,$7,$8,$9) on conflict do nothing returning id`, [b.provider_code, b.account_ref, b.currency, b.period_start, b.period_end, b.opening_minor, b.closing_minor, fileHash, actor])).rows[0];
  if (!run) throw new AppError('DUPLICATE', 409, 'This statement has already been imported.');   // duplicate file protection
  for (const it of b.items) {
    await c.query(`insert into reconciliation_items (run_id, provider_line_ref, direction, amount_minor, fee_minor, currency, settlement_at) values ($1,$2,$3,$4,$5,$6,$7)
                   on conflict do nothing`, [run.id, it.provider_line_ref, it.direction, it.amount_minor, it.fee_minor, it.currency, it.settlement_at ?? null]);
  }
  return { resourceId: run.id, after: { items: b.items.length, file_hash: fileHash }, result: { run_id: run.id, items: b.items.length } };
}));
admin.post('/reconciliation/runs/:id/match', ...act({ roles: ROLES.finance, action: 'recon.run.match', resourceType: 'reconciliation_run', schema: z.object({ reason }) }, async ({ c, req }) => {
  const r = (await c.query(`select recon_match_run($1) r`, [uuid(req.params.id)])).rows[0].r;
  return { resourceId: req.params.id, after: r, result: r };
}));
admin.get('/reconciliation/runs', ...read([...ROLES.finance, ...ROLES.audit], async () => (await q(`select * from reconciliation_runs order by created_at desc limit 50`)).rows));
admin.get('/reconciliation/runs/:id', ...read([...ROLES.finance, ...ROLES.audit], async (req) => {
  const run = (await q(`select * from reconciliation_runs where id=$1`, [uuid(req.params.id)])).rows[0];
  if (!run) throw new AppError('NOT_FOUND', 404, 'Not found.');
  return { run, exceptions: (await q(`select * from reconciliation_items where run_id=$1 and match_state <> 'matched' order by due_at`, [req.params.id])).rows };
}));
admin.post('/reconciliation/items/:id/resolve', ...act({ roles: ROLES.finance, action: 'recon.item.resolve', resourceType: 'reconciliation_item', schema: z.object({ resolution_ref: z.string().min(3).max(300), reason }) }, async ({ c, actor, req }, b) => {
  await c.query(`select recon_resolve_item($1,$2,$3)`, [uuid(req.params.id), b.resolution_ref, actor]);
  return { resourceId: req.params.id, after: { resolution_ref: b.resolution_ref }, result: { resolved: true } };
}));
admin.post('/reconciliation/runs/:id/close', ...act({ roles: ROLES.finance, action: 'recon.run.close', resourceType: 'reconciliation_run', schema: z.object({ variance_note: z.string().max(500).optional(), reason }) }, async ({ c, actor, req }, b) => {
  await c.query(`select recon_close_run($1,$2,$3)`, [uuid(req.params.id), actor, b.variance_note ?? null]);
  return { resourceId: req.params.id, after: { state: 'closed' }, result: { state: 'closed' } };
}));

admin.get('/ledger/trial-balance', ...read([...ROLES.finance, ...ROLES.audit], async () => (await q(
  `select a.code, a.account_type, a.currency, cur.minor_exponent, count(*)::int accounts,
          sum(b.balance_minor)::bigint balance_minor
     from ledger_accounts a join ledger_balances b on b.account_id = a.id
     join currencies cur on cur.code=a.currency
    group by a.code, a.account_type, a.currency, cur.minor_exponent order by a.currency, a.code`)).rows));
admin.get('/ledger/accounts', ...read([...ROLES.finance, ...ROLES.audit], async () => (await q(
  `select a.id, a.code, a.account_type, a.currency, cur.minor_exponent, b.balance_minor
     from ledger_accounts a join ledger_balances b on b.account_id=a.id
     join currencies cur on cur.code=a.currency
    order by a.currency, a.code, a.id limit 500`)).rows));
admin.get('/ledger/verify', ...read([...ROLES.finance, ...ROLES.audit], async () => {
  const d = (await q(`select * from verify_ledger_balances()`)).rows;
  return { ok: d.length === 0, discrepancies: d };
}));

// ============================================================ roles, support, audit, metrics
admin.get('/roles', ...read([...ROLES.super, ...ROLES.audit], async () => (await q(`select id, auth_user_id, role_code, granted_by, granted_at, expires_at, revoked_at from user_roles order by granted_at desc limit 200`)).rows));
admin.post('/roles/grant', ...act({ roles: ROLES.super, action: 'role.grant', resourceType: 'user_role', status: 201,
  schema: z.object({ user_id: z.string().uuid(), role_code: z.enum(['support_agent', 'kyc_analyst', 'campaign_reviewer', 'finance_operator', 'compliance_officer', 'market_approver', 'super_admin', 'auditor']), expires_at: z.string().datetime().optional(), reason }) },
  async ({ c, actor }, b) => {
    if (b.user_id === actor) throw new AppError('DUAL_CONTROL_REQUIRED', 409, 'You cannot grant a role to yourself.');
    const r = (await c.query(`insert into user_roles (auth_user_id, role_code, granted_by, expires_at, grant_reason) values ($1,$2,$3,$4,$5) returning id`, [b.user_id, b.role_code, actor, b.expires_at ?? null, b.reason])).rows[0];
    return { resourceId: r.id, after: { user_id: b.user_id, role: b.role_code }, result: { id: r.id } };
  }));
admin.post('/roles/:id/revoke', ...act({ roles: ROLES.super, action: 'role.revoke', resourceType: 'user_role', schema: z.object({ reason }) }, async ({ c, req }) => {
  const r = await c.query(`update user_roles set revoked_at=now() where id=$1 and revoked_at is null returning auth_user_id, role_code`, [uuid(req.params.id)]);
  if (!r.rowCount) throw new AppError('NOT_FOUND', 404, 'Not found.');
  return { resourceId: req.params.id, after: { revoked: true, role: r.rows[0].role_code }, result: { revoked: true } };
}));

admin.get('/support/cases', ...read(ROLES.support, async (req) => (await q(`select id, user_id, category, priority, state, subject, opened_at, due_at from support_cases where ($1::text is null or state=$1) order by due_at limit 100`, [req.query.state ?? null])).rows));
admin.get('/support/cases/:id', ...read(ROLES.support, async (req) => {
  const id = uuid(req.params.id);
  const ticket = (await q("select id, user_id, category, priority, state, subject, opened_at, due_at, resolved_at, related_resource_type, related_resource_id from support_cases where id=$1", [id])).rows[0];
  if (!ticket) throw new AppError('NOT_FOUND', 404, 'Support case not found.');
  const messages = (await q("select id, sender_type, sender_id, visibility, body, created_at from support_messages where case_id=$1 order by created_at asc, id asc", [id])).rows;
  await audit({ query: (t: string, p?: any[]) => q(t, p) } as any, {
    actor: req.auth!.userId, role: req.staff!.roles[0], action: 'support.case.view', resourceType: 'support_case', resourceId: id, requestId: req.id,
  });
  return { case: ticket, messages };
}));

admin.post('/support/cases/:id/messages', ...act({ roles: ROLES.support, action: 'support.case.reply', resourceType: 'support_case',
  schema: z.object({ message: z.string().trim().min(1).max(4000), reason: z.string().trim().min(3).max(500).default('support_reply') }) },
  async ({ c, actor, req }, b) => {
    const id = uuid(req.params.id);
    const ticket = (await c.query("select id, user_id, state from support_cases where id=$1 for update", [id])).rows[0];
    if (!ticket) throw new AppError('NOT_FOUND', 404, 'Support case not found.');
    if (ticket.state === 'closed') throw new AppError('INVALID_STATE', 409, 'This support case is closed.');
    const message = (await c.query(
      "insert into support_messages (case_id, sender_type, sender_id, visibility, body) values ($1,'staff',$2,'public',$3) returning id, created_at",
      [id, actor, b.message],
    )).rows[0];
    await c.query("update support_cases set state='waiting_user', assigned_to=$2, resolved_at=null where id=$1", [id, actor]);
    await c.query("select outbox_enqueue('notification.send','support_case',$1,$2::jsonb,$3)",
      [id, JSON.stringify({ user_id: ticket.user_id, template: 'support_reply', resource_type: 'support_case', resource_id: id }), 'notify:support_reply:' + message.id]);
    return { resourceId: id, before: { state: ticket.state }, after: { state: 'waiting_user' }, result: { state: 'waiting_user', message_id: message.id } };
  }));
admin.post('/support/cases/:id/update', ...act({ roles: ROLES.support, action: 'support.case.update', resourceType: 'support_case',
  schema: z.object({ state: z.enum(['in_progress', 'waiting_user', 'resolved', 'closed']), outcome_code: z.string().max(60).optional(), reason }) }, async ({ c, actor, req }, b) => {
  const id = uuid(req.params.id);
  const before = (await c.query(`select state from support_cases where id=$1 for update`, [id])).rows[0];
  if (!before) throw new AppError('NOT_FOUND', 404, 'Support case not found.');
  if (before.state === 'closed') throw new AppError('INVALID_STATE', 409, 'Closed support cases cannot be changed.');
  await c.query(`update support_cases set state=$2, outcome_code=coalesce($3,outcome_code), assigned_to=coalesce(assigned_to,$4),
    resolved_at = case when $2 in ('resolved','closed') then coalesce(resolved_at,now()) else null end where id=$1`,
    [id, b.state, b.outcome_code ?? null, actor]);
  return { resourceId: id, before, after: { state: b.state }, result: { state: b.state } };
}));

// ============================================================ membership and referral oversight
// These records are operational/financial data. Published terms are immutable, and payouts are never edited here.
admin.get('/memberships/approvals', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async () => (await q(
  `select pay.id as payment_id, m.id as membership_id, m.user_id, profile.legal_first_name, profile.legal_last_name, profile.display_name, profile.phone_e164, profile.country_code as member_country_code, auth_user.email as member_email, (auth_user.email_confirmed_at is not null) as email_verified, identity.status as identity_status, profile.created_at as member_created_at, target.country_code,
          'initial_purchase'::text as request_type, null::text as from_rank, target.display_name as selected_rank,
          pay.amount_minor, pay.currency, cur.minor_exponent, pay.paid_at as settled_at, pay.created_at as requested_at
     from membership_payments pay join memberships m on m.id=pay.membership_id
     join membership_products target on target.id=m.product_id join currencies cur on cur.code=pay.currency
     left join profiles profile on profile.user_id=m.user_id
     left join auth.users auth_user on auth_user.id=m.user_id
     left join lateral (select status from kyc_cases where user_id=m.user_id order by opened_at desc limit 1) identity on true
    where pay.state='settled' and m.state='pending' and m.approval_state='pending_approval'
    union all
   select pay.id as payment_id, m.id as membership_id, m.user_id, profile.legal_first_name, profile.legal_last_name, profile.display_name, profile.phone_e164, profile.country_code as member_country_code, auth_user.email as member_email, (auth_user.email_confirmed_at is not null) as email_verified, identity.status as identity_status, profile.created_at as member_created_at, target.country_code,
          'rank_upgrade'::text as request_type, source.display_name as from_rank, target.display_name as selected_rank,
          u.amount_minor, u.currency, cur.minor_exponent, pay.paid_at as settled_at, pay.created_at as requested_at
     from membership_upgrades u join membership_payments pay on pay.id=u.payment_id
     join memberships m on m.id=u.membership_id join membership_products source on source.id=u.from_product_id
     join membership_products target on target.id=u.to_product_id join currencies cur on cur.code=u.currency
     left join profiles profile on profile.user_id=m.user_id
     left join auth.users auth_user on auth_user.id=m.user_id
     left join lateral (select status from kyc_cases where user_id=m.user_id order by opened_at desc limit 1) identity on true
    where pay.state='settled' and u.state='pending_approval'
    order by settled_at asc limit 200`)).rows));

admin.post('/memberships/payments/:paymentId/confirm-settlement', ...act({
  roles: [...ROLES.finance, ...ROLES.super],
  action: 'membership.payment.settlement.confirm',
  resourceType: 'membership_payment',
  schema: z.object({
    provider_ref: z.string().trim().min(3).max(200),
    confirmed_received: z.literal(true),
    reason,
  }),
}, async ({ c, req }, b) => {
  const paymentId = uuid(req.params.paymentId);
  const payment = (await c.query(
    'select pay.id, pay.membership_id, m.user_id, pay.provider_code, pay.amount_minor, pay.currency, pay.tax_minor, pay.fee_minor, pay.state ' +
    'from membership_payments pay join memberships m on m.id=pay.membership_id where pay.id=$1 for update of pay',
    [paymentId],
  )).rows[0];
  if (!payment) throw new AppError('NOT_FOUND', 404, 'Membership payment not found.');
  if (payment.state !== 'pending') {
    throw new AppError('INVALID_STATE', 409, 'Only pending membership payments can be confirmed.');
  }

  const outcome = (await c.query(
    'select settle_membership_payment($1,$2,$3,$4,$5,$6,$7,$8) as outcome',
    [payment.provider_code, b.provider_ref, payment.id, payment.amount_minor, payment.currency,
      payment.tax_minor, payment.fee_minor, req.id],
  )).rows[0].outcome;
  const template = outcome === 'membership_pending_approval' ? 'membership_approval_pending'
    : outcome === 'upgrade_pending_approval' ? 'membership_upgrade_approval_pending' : null;
  if (template) {
    await c.query("select outbox_enqueue('notification.send','membership',$1,$2::jsonb,$3)",
      [payment.id, JSON.stringify({ user_id: payment.user_id, template, resource_type: 'membership_payment', resource_id: payment.id }),
        'notify:' + template + ':' + payment.id]);
  }

  return {
    resourceId: payment.id,
    before: { state: payment.state },
    after: { state: 'settled', provider_ref: b.provider_ref, provider_code: payment.provider_code, amount_minor: payment.amount_minor, currency: payment.currency },
    result: { payment_id: payment.id, state: 'settled', outcome, next_step: 'membership_approval' },
  };
}));
admin.post('/memberships/approvals/:paymentId/approve', ...act({ roles: [...ROLES.finance, ...ROLES.super],
  action: 'membership.selection.approve', resourceType: 'membership_payment', schema: z.object({ reason }) },
  async ({ c, actor, req }, b) => {
    const paymentId = uuid(req.params.paymentId);
    const decision = (await c.query(`select approve_membership_payment($1,$2,$3) as decision`, [paymentId, actor, b.reason])).rows[0].decision;
    const template = decision.kind === 'rank_upgrade' ? 'membership_upgrade_settled' : 'membership_activated';
    await c.query("select outbox_enqueue('notification.send','membership',$1,$2::jsonb,$3)",
      [decision.membership_id, JSON.stringify({ user_id: decision.user_id, template, resource_type: 'membership', resource_id: decision.membership_id }), 'notify:' + template + ':' + paymentId]);
    return { resourceId: paymentId, before: { approval: 'pending_approval' }, after: decision,
      result: { ...decision, approval: 'approved', note: 'The paid rank selection is now active.' } };
  }));

admin.get('/memberships/products', ...read(ROLES.readAll, async () => (await q(
  `select p.id, p.code, p.version, p.display_name, p.feature_entitlements, p.price_minor, p.currency, cur.minor_exponent,
          p.billing_period, p.term_days, p.country_code, p.active_from, p.active_to, p.published_at,
          case when p.published_at is null then 'draft' when p.active_to is not null and p.active_to <= now() then 'ended'
               when p.active_from > now() then 'scheduled' else 'published' end as publication_state
     from membership_products p join currencies cur on cur.code=p.currency order by p.country_code, p.price_minor, p.version desc`)).rows));

admin.get('/memberships/summary', ...read(ROLES.readAll, async () => {
  const [memberships, payments, products] = await Promise.all([
    q(`select state, count(*)::int as count from memberships group by state order by state`),
    q(`select state, currency, count(*)::int as count, coalesce(sum(amount_minor),0)::bigint as amount_minor
         from membership_payments group by state, currency order by state, currency`),
    q(`select count(*)::int as count from membership_products where published_at is not null and active_from <= now() and (active_to is null or active_to > now())`),
  ]);
  return { memberships: memberships.rows, payments: payments.rows, active_products: products.rows[0]?.count ?? 0 };
}));

admin.get('/memberships/instances', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async (req) => (await q(
  `select m.id, m.user_id, p.display_name, p.code as product_code, p.country_code, m.state, m.approval_state, m.approved_at, m.starts_at, m.ends_at,
          m.auto_renew, m.created_at, last_payment.state as latest_payment_state, last_payment.amount_minor as latest_payment_minor,
          last_payment.currency as latest_payment_currency, last_payment.paid_at
     from memberships m join membership_products p on p.id=m.product_id
     left join lateral (select state, amount_minor, currency, paid_at from membership_payments where membership_id=m.id order by created_at desc limit 1) last_payment on true
    where ($1::text is null or m.state=$1) order by m.created_at desc limit 100`, [req.query.state ?? null])).rows));

admin.get('/memberships/payments', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async (req) => (await q(
  `select pay.id, pay.membership_id, m.user_id, p.display_name, p.country_code, pay.provider_code, pay.provider_ref, profile.legal_first_name, profile.legal_last_name, profile.display_name as member_display_name, profile.phone_e164, profile.country_code as member_country_code, auth_user.email as member_email, (auth_user.email_confirmed_at is not null) as email_verified, identity.status as identity_status, profile.created_at as member_created_at, pay.amount_minor, pay.currency,
          cur.minor_exponent, pay.state, pay.paid_at, pay.refunded_minor, pay.created_at,
          case when upgrade.id is null then 'initial_purchase' else 'rank_upgrade' end as payment_type,
          from_plan.display_name as from_rank, to_plan.display_name as to_rank
     from membership_payments pay join memberships m on m.id=pay.membership_id
     join membership_products p on p.id=m.product_id join currencies cur on cur.code=pay.currency
     left join profiles profile on profile.user_id=m.user_id
     left join auth.users auth_user on auth_user.id=m.user_id
     left join lateral (select status from kyc_cases where user_id=m.user_id order by opened_at desc limit 1) identity on true
     left join membership_upgrades upgrade on upgrade.payment_id=pay.id
     left join membership_products from_plan on from_plan.id=upgrade.from_product_id
     left join membership_products to_plan on to_plan.id=upgrade.to_product_id
    where ($1::text is null or pay.state=$1) order by pay.created_at desc limit 100`, [req.query.state ?? null])).rows));

admin.get('/memberships/upgrades', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async (req) => (await q(
  `select u.id, u.membership_id, m.user_id, from_plan.display_name as from_rank, to_plan.display_name as to_rank,
          u.amount_minor, u.currency, cur.minor_exponent, u.state, u.created_at, u.settled_at
     from membership_upgrades u join memberships m on m.id=u.membership_id
     join membership_products from_plan on from_plan.id=u.from_product_id
     join membership_products to_plan on to_plan.id=u.to_product_id
     join currencies cur on cur.code=u.currency
    where ($1::text is null or u.state=$1) order by u.created_at desc limit 100`, [req.query.state ?? null])).rows));

admin.get('/referrals/programs', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async () => (await q(
  `select id, country_code, currency, version, state, commission_bps, reward_basis, legal_review_ref, approval_ticket,
          proposed_by, approved_by, reviewed_at, effective_from, effective_to, created_at
     from referral_programs order by country_code, currency, version desc limit 200`)).rows));

admin.get('/referrals/summary', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async () => {
  const [totals, amounts, programs] = await Promise.all([
    q(`with attributed as (
         select ra.referred_user_id, rc.id as commission_id,
                exists(select 1 from memberships m join membership_payments p on p.membership_id=m.id where m.user_id=ra.referred_user_id and p.state='settled') as has_settled
           from referral_attributions ra left join referral_commissions rc on rc.referred_user_id=ra.referred_user_id
       ) select count(*)::int as total, count(*) filter (where commission_id is not null)::int as rewarded,
                count(*) filter (where commission_id is null and has_settled)::int as settled_without_reward,
                count(*) filter (where commission_id is null and not has_settled)::int as awaiting_payment from attributed`),
    q(`select rc.currency, cur.minor_exponent, count(*)::int as count, coalesce(sum(rc.amount_minor),0)::bigint as amount_minor
         from referral_commissions rc join currencies cur on cur.code=rc.currency group by rc.currency, cur.minor_exponent order by rc.currency`),
    q(`select state, count(*)::int as count from referral_programs group by state order by state`),
  ]);
  return { totals: totals.rows[0], credited_by_currency: amounts.rows, programs_by_state: programs.rows };
}));

admin.get('/referrals/activity', ...read([...ROLES.finance, ...ROLES.compliance, ...ROLES.audit], async (req) => (await q(
  `with activity as (
     select ra.referrer_user_id, ra.referred_user_id, ra.country_code, ra.attributed_at,
            rc.amount_minor, rc.currency, cur.minor_exponent, rc.credited_at,
            case when rc.id is not null then 'rewarded'
                 when exists(select 1 from memberships m join membership_payments p on p.membership_id=m.id where m.user_id=ra.referred_user_id and p.state='settled') then 'settled_without_reward'
                 when exists(select 1 from memberships m join membership_payments p on p.membership_id=m.id where m.user_id=ra.referred_user_id and p.state='pending') then 'payment_pending'
                 else 'awaiting_payment' end as progress_state
       from referral_attributions ra left join referral_commissions rc on rc.referred_user_id=ra.referred_user_id
            left join currencies cur on cur.code=rc.currency
  ) select * from activity where ($1::text is null or progress_state=$1) order by attributed_at desc limit 100`, [req.query.state ?? null])).rows));
admin.get('/audit', ...read(ROLES.audit, async (req) => {
  const lim = pageSize(req.query.limit, 50, 200);
  const cur = decodeCursor(req.query.cursor as string | undefined);
  const r = await q(`select seq, id, actor_user_id, actor_role, action, resource_type, resource_id, reason_code, approval_ref, request_id, created_at from admin_audit_events
      ${cur ? 'where seq < $2' : ''} order by seq desc limit $1`, cur ? [lim + 1, cur.seq] : [lim + 1]);
  const rows = r.rows.slice(0, lim);
  return { events: rows, next_cursor: r.rows.length > lim ? encodeCursor({ seq: rows[rows.length - 1].seq }) : null };
}));
admin.get('/audit/verify', ...read(ROLES.audit, async () => { const d = (await q(`select * from audit_verify_chain()`)).rows; return { intact: d.length === 0, problems: d }; }));

admin.get('/metrics', ...read(ROLES.readAll, async () => {
  const one = async (sql: string) => (await q(sql)).rows;
  return {
    as_of: new Date().toISOString(),
    funded_vs_spent: await one(`select currency, sum(amount_minor) filter (where state='consumed')::bigint spent_minor, sum(amount_minor) filter (where state='reserved')::bigint reserved_minor from campaign_budget_reservations group by currency`),
    verified_outcomes_24h: (await one(`select count(*)::int n from reward_awards where awarded_at > now() - interval '24 hours'`))[0].n,
    payouts_by_state: await one(`select state, count(*)::int n, coalesce(sum(amount_minor),0)::bigint amount_minor from payout_requests group by state`),
    oldest_unsettled_payout_hours: (await one(`select coalesce(round(extract(epoch from (now() - min(requested_at)))/3600),0)::int h from payout_requests where state in ('requested','screening','queued','submitted','processing')`))[0].h,
    webhook_failures: (await one(`select count(*)::int n from provider_webhook_events where processing_state='failed'`))[0].n,
    outbox: await one(`select state, count(*)::int n from outbox_events group by state`),
    open_recon_exceptions: (await one(`select count(*)::int n from reconciliation_items where match_state <> 'matched' and resolved_at is null`))[0].n,
    kyc: await one(`select status, count(*)::int n from kyc_cases group by status`),
    identity_attention: (await one(`select count(*)::int n from kyc_cases where status in ('pending','more_information','escalated')`))[0].n,
    task_reviews_pending: (await one(`select count(*)::int n from task_submissions where status='needs_review'`))[0].n,
    support_cases_by_state: await one(`select state, count(*)::int n from support_cases where state in ('open','in_progress','waiting_user') group by state`),
    active_memberships: (await one(`select count(*)::int n from memberships where state='active' and ends_at > now()`))[0].n,
    pending_membership_payments: (await one(`select count(*)::int n from membership_payments where state='pending'`))[0].n,
    referral_rewards: (await one(`select count(*)::int n from referral_commissions`))[0].n,
    holds_past_review: (await one(`select count(*)::int n from risk_holds where released_at is null and review_at < now()`))[0].n,
    suspense_minor: await one(`select a.currency, sum(b.balance_minor)::bigint balance_minor from ledger_accounts a join ledger_balances b on b.account_id=a.id where a.code='SUSPENSE' group by a.currency`),
    ledger_ok: (await one(`select count(*)::int n from verify_ledger_balances()`))[0].n === 0,
  };
}));
