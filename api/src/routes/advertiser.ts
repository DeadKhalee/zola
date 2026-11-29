import { Router } from 'express';
import { z } from 'zod';
import { q, tx } from '../db';
import { AppError } from '../errors';
import { h, idem } from '../lib/http';
import { requireAuth } from '../middleware/auth';
import { mustProvider } from '../providers';
import { randomUUID } from 'crypto';

export const advertiser = Router();
advertiser.use(['/advertisers', '/campaigns'], requireAuth);

async function member(advId: string, uid: string, roles: string[]) {
  z.string().uuid().parse(advId);
  const r = await q(`select role from advertiser_members where advertiser_id=$1 and user_id=$2 and revoked_at is null`, [advId, uid]);
  // 404 (not 403) for non-members: do not reveal that another tenant's resource exists
  if (!r.rowCount) throw new AppError('NOT_FOUND', 404, 'Not found.');
  if (!roles.includes(r.rows[0].role)) throw new AppError('FORBIDDEN', 403, 'You do not have permission for this action.');
}
async function campaignAdv(cid: string) {
  z.string().uuid().parse(cid);
  const r = await q(`select advertiser_id, country_code, state from campaigns where id=$1`, [cid]);
  if (!r.rowCount) throw new AppError('NOT_FOUND', 404, 'Not found.');
  return r.rows[0];
}

advertiser.post('/advertisers', h(async (req, res) => {
  const b = z.object({
    legal_name: z.string().trim().min(2).max(200), trading_name: z.string().trim().max(200).optional(),
    registration_country: z.string().length(2).transform((s) => s.toUpperCase()), registration_number: z.string().trim().min(2).max(60),
    tax_id_ref: z.string().max(60).optional(),
  }).parse(req.body);
  const out = await tx(async (c) => {
    const a = (await c.query(
      `insert into advertisers (legal_name, trading_name, registration_country, registration_number, tax_id_ref) values ($1,$2,$3,$4,$5) returning id, status`,
      [b.legal_name, b.trading_name ?? null, b.registration_country, b.registration_number, b.tax_id_ref ?? null])).rows[0];
    await c.query(`insert into advertiser_members (advertiser_id, user_id, role, accepted_at) values ($1,$2,'owner',now())`, [a.id, req.auth!.userId]);
    return a;
  });
  res.status(201);
  return { ...out, note: 'Your business must be approved (KYB) before you can fund campaigns.' };
}));

advertiser.get('/advertisers/me', h(async (req) => {
  const r = await q(`select a.id, a.legal_name, a.status, m.role from advertisers a join advertiser_members m on m.advertiser_id = a.id where m.user_id=$1 and m.revoked_at is null`, [req.auth!.userId]);
  return r.rows;
}));

advertiser.post('/advertisers/:id/campaigns', h(async (req, res) => {
  await member(req.params.id, req.auth!.userId, ['owner', 'admin', 'member']);
  const b = z.object({
    internal_name: z.string().min(2).max(120), objective: z.string().min(2).max(300),
    country_code: z.string().length(2).transform((s) => s.toUpperCase()),
    starts_at: z.string().datetime().optional(), ends_at: z.string().datetime().optional(),
  }).parse(req.body);
  const r = await q(`insert into campaigns (advertiser_id, country_code, internal_name, objective, starts_at, ends_at, created_by) values ($1,$2,$3,$4,$5,$6,$7) returning id, state`,
    [req.params.id, b.country_code, b.internal_name, b.objective, b.starts_at ?? null, b.ends_at ?? null, req.auth!.userId]);
  res.status(201);
  return r.rows[0];
}));

const versionBody = z.object({
  task_type: z.enum(['survey_answers', 'provider_callback', 'manual_review']),
  title: z.string().min(3).max(120), instructions: z.string().min(10).max(4000),
  criteria_json: z.record(z.any()).default({}),
  reward_amount_minor: z.number().int().nonnegative(), fee_minor: z.number().int().nonnegative().default(0),
  points_awarded: z.number().int().nonnegative().optional(),
  max_outcomes: z.number().int().positive().max(1_000_000), time_limit_minutes: z.number().int().min(1).max(10080).default(60),
  privacy_notice_version: z.string().max(20), terms_version: z.string().max(20),
  valid_from: z.string().datetime().optional(), valid_to: z.string().datetime().optional(),
});

advertiser.post('/campaigns/:cid/versions', h(async (req, res) => {
  const camp = await campaignAdv(req.params.cid);
  await member(camp.advertiser_id, req.auth!.userId, ['owner', 'admin', 'member']);
  const b = versionBody.parse(req.body);
  const mk = (await q(`select payout_currency from market_current($1)`, [camp.country_code])).rows[0];
  if (!mk?.payout_currency) throw new AppError('MARKET_TASKS_DISABLED', 403, 'This market is not configured for campaigns.');
  const r = await q(
    `insert into campaign_versions (campaign_id, version, country_code, task_type, title, instructions, criteria_json, reward_currency,
        reward_amount_minor, fee_minor, advertiser_charge_minor, points_awarded, max_outcomes, time_limit_minutes,
        privacy_notice_version, terms_version, valid_from, valid_to, created_by)
     values ($1,(select coalesce(max(version),0)+1 from campaign_versions where campaign_id=$1),$2,$3,$4,$5,$6::jsonb,$7,$8::bigint,$9::bigint,$8::bigint+$9::bigint,$10,$11,$12,$13,$14,coalesce($15,now()),$16,$17)
     returning id, version, moderation_status, reward_amount_minor, fee_minor, advertiser_charge_minor, reward_currency`,
    [req.params.cid, camp.country_code, b.task_type, b.title, b.instructions, JSON.stringify(b.criteria_json), mk.payout_currency,
     b.reward_amount_minor, b.fee_minor, b.points_awarded ?? null, b.max_outcomes, b.time_limit_minutes, b.privacy_notice_version,
     b.terms_version, b.valid_from ?? null, b.valid_to ?? null, req.auth!.userId]);
  res.status(201);
  return r.rows[0];
}));

advertiser.post('/campaigns/:cid/versions/:vid/submit', h(async (req) => {
  const camp = await campaignAdv(req.params.cid);
  await member(camp.advertiser_id, req.auth!.userId, ['owner', 'admin', 'member']);
  z.string().uuid().parse(req.params.vid);
  return tx(async (c) => {
    const r = await c.query(`update campaign_versions set moderation_status='submitted' where id=$1 and campaign_id=$2 and moderation_status in ('draft','rejected') returning id, version, moderation_status`, [req.params.vid, req.params.cid]);
    if (!r.rowCount) throw new AppError('INVALID_STATE', 409, 'This version cannot be submitted.');
    await c.query(`update campaigns set state='in_review' where id=$1 and state in ('draft','rejected','in_review')`, [req.params.cid]);
    return r.rows[0];
  });
}));

advertiser.post('/campaigns/:cid/funding-intents', idem('campaign.fund', async (req, res) => {
  const camp = await campaignAdv(req.params.cid);
  await member(camp.advertiser_id, req.auth!.userId, ['owner', 'admin']);
  const b = z.object({ amount_minor: z.number().int().positive(), currency: z.string().length(3).transform((s) => s.toUpperCase()) }).parse(req.body);
  const mk = (await q(`select pc.provider_code from market_current($1) m join provider_configs pc on pc.id = m.provider_config_id`, [camp.country_code])).rows[0];
  const providerCode = mk?.provider_code ?? 'mock';
  const intentRef = 'fi_' + randomUUID();
  const ev = (await q(`select * from create_funding_intent($1,$2,$3,$4,$5,$6,$7)`, [req.params.cid, providerCode, b.amount_minor, b.currency, intentRef, req.header('idempotency-key'), req.auth!.userId])).rows[0];
  const s = await mustProvider(providerCode).createFundingSession({ intentRef: ev.provider_intent_ref, amountMinor: ev.amount_minor, currency: ev.currency, advertiserId: ev.advertiser_id });
  res.status(201);
  // Funds are NOT spendable until a trusted settlement event arrives.
  return { id: ev.id, status: ev.status, amount: { amount_minor: ev.amount_minor, currency: ev.currency }, checkout_url: s.checkoutUrl, note: 'Budget becomes available only after the payment settles.' };
}));

advertiser.get('/campaigns/:cid/report', h(async (req) => {
  const camp = await campaignAdv(req.params.cid);
  await member(camp.advertiser_id, req.auth!.userId, ['owner', 'admin', 'member', 'viewer']);
  const r = (await q(
    `select
       (select coalesce(sum(amount_minor),0)::bigint from campaign_funding_events where campaign_id=$1 and kind='funding' and status='settled') funded_minor,
       (select coalesce(sum(amount_minor),0)::bigint from campaign_budget_reservations where campaign_id=$1 and state='reserved') reserved_minor,
       (select coalesce(sum(amount_minor),0)::bigint from campaign_budget_reservations where campaign_id=$1 and state='consumed') spent_minor,
       (select count(*)::int from reward_awards where campaign_id=$1) verified_outcomes,
       (select count(*)::int from task_assignments where campaign_id=$1 and status='rejected') rejected,
       (select count(*)::int from task_assignments where campaign_id=$1 and status='expired') expired,
       (select count(*)::int from task_assignments where campaign_id=$1) assigned`, [req.params.cid])).rows[0];
  // aggregate only — no participant identity (data minimisation)
  return { campaign_id: req.params.cid, ...r, available_minor: r.funded_minor - r.spent_minor - r.reserved_minor };
}));
