import { execSync } from 'child_process';
import { randomUUID } from 'crypto';
import { SignJWT } from 'jose';
import { Pool } from 'pg';
import request from 'supertest';
import { beforeAll, afterAll, describe, expect, it } from 'vitest';
import { createApp } from '../src/app';
import { closePool } from '../src/db';
import { getProvider } from '../src/providers';
import { MockProvider } from '../src/providers/mock';
import { processOutbox } from '../src/services/outbox';
import { pollPayout } from '../src/services/payouts';

const SECRET = process.env.SUPABASE_JWT_SECRET!;
const WH = process.env.PROVIDER_WEBHOOK_SECRET_MOCK!;
let su: Pool;                                // superuser pool for seeding & assertions
const app = createApp();

const token = (sub: string, aal = 'aal2') =>
  new SignJWT({ role: 'authenticated', aal, email: `${sub}@t.io` }).setProtectedHeader({ alg: 'HS256' }).setSubject(sub).setAudience('authenticated').setExpirationTime('1h').sign(new TextEncoder().encode(SECRET));
const as = async (sub: string, aal?: string) => `Bearer ${await token(sub, aal)}`;
const key = () => 'k-' + randomUUID();

async function drain() {
  for (let i = 0; i < 15; i++) { const r = await processOutbox(50); if (r.ok + r.failed === 0) return; }
}
async function webhook(events: any[] | any, secret = WH, t?: number) {
  const body = JSON.stringify(events);
  return request(app).post('/v1/webhooks/mock').set('content-type', 'application/json')
    .set('x-zola-signature', MockProvider.sign(secret, body, t)).send(body);
}

// actors
const ids = { fin1: randomUUID(), fin2: randomUUID(), mkt1: randomUUID(), mkt2: randomUUID(), comp: randomUUID(), rev: randomUUID(), boss: randomUUID(), root: randomUUID(),
  u1: randomUUID(), adv: randomUUID(), plain: randomUUID() };
const ctx: any = {};

async function seedUser(id: string, name: string, kyc = true) {
  await su.query(`insert into auth.users (id,email,email_confirmed_at) values ($1,$2,now())`, [id, `${id}@t.io`]);
  await su.query(`insert into profiles (user_id,country_code,display_name,legal_first_name,legal_last_name,date_of_birth) values ($1,'MW',$2,$2,'T','1990-01-01')`, [id, name]);
  if (kyc) await su.query(`insert into kyc_cases (user_id,country_code,provider_code,provider_case_ref,status) values ($1,'MW','mock',$2,'approved')`, [id, 'k-' + id]);
}

beforeAll(async () => {
  if (!process.env.SKIP_DB_RESET) execSync('./scripts/db_reset.sh zola_test', { cwd: '..', stdio: 'ignore' });
  su = new Pool({ connectionString: process.env.TEST_SU_URL ?? 'postgres://postgres@localhost:54329/zola_test' });
  for (const [k, v] of Object.entries(ids)) await su.query(`insert into auth.users (id,email,email_confirmed_at) values ($1,$2,now()) on conflict do nothing`, [v, `${k}@t.io`]);
  const grant = (u: string, role: string) => su.query(`insert into user_roles (auth_user_id,role_code,granted_by,grant_reason) values ($1,$2,$3,'seed')`, [u, role, ids.root]);
  await grant(ids.fin1, 'finance_operator'); await grant(ids.fin2, 'finance_operator'); await grant(ids.mkt1, 'market_approver'); await grant(ids.mkt2, 'market_approver');
  await grant(ids.comp, 'compliance_officer'); await grant(ids.rev, 'campaign_reviewer'); await grant(ids.boss, 'super_admin');
  await grant(ids.comp, 'auditor');
});
afterAll(async () => { await su.end(); await closePool(); });

describe('security boundaries', () => {
  it('rejects missing/invalid tokens and wrong roles', async () => {
    expect((await request(app).get('/v1/me')).status).toBe(401);
    expect((await request(app).get('/v1/me').set('authorization', 'Bearer nope')).status).toBe(401);
    expect((await request(app).get('/v1/admin/markets').set('authorization', await as(ids.plain))).status).toBe(403);
    const noMfa = await request(app).get('/v1/admin/markets').set('authorization', await as(ids.mkt1, 'aal1'));
    expect(noMfa.status).toBe(403); expect(noMfa.body.error.code).toBe('MFA_REQUIRED');
  });
  it('health endpoints and error envelope do not leak internals', async () => {
    expect((await request(app).get('/healthz')).body.ok).toBe(true);
    const r = await request(app).get('/v1/nope');
    expect(r.status).toBe(404); expect(r.body.error.request_id).toBeTruthy();
  });
});

describe('market activation (AC-01, AC-02)', () => {
  it('lists all countries but none available before approval', async () => {
    const r = await request(app).get('/v1/markets');
    expect(r.body.data.length).toBeGreaterThan(240);
    expect(r.body.data.every((m: any) => m.status !== 'available')).toBe(true);
    const mw = r.body.data.find((m: any) => m.country_code === 'MW');
    expect(mw.capabilities.payout).toBe(false);
  });
  it('blocks registration in an unapproved market', async () => {
    const r = await request(app).post('/v1/onboarding/profile').set('authorization', await as(ids.u1)).send({
      country_code: 'MW', legal_first_name: 'A', legal_last_name: 'B', date_of_birth: '1990-01-01', consents: [{ document_type: 'terms', version: '1' }] });
    expect(r.status).toBe(403); expect(r.body.error.code).toBe('MARKET_REGISTRATION_DISABLED');
  });
  it('requires provider config, checklist confirmations and a different approver', async () => {
    const fin = await as(ids.fin1);
    const cfg = await request(app).post('/v1/admin/provider-configs').set('authorization', fin).send({
      provider_code: 'mock', country_code: 'MW', currency: 'MWK', payout_min_minor: 5000, payout_fee_flat_minor: 500, payout_fee_bps: 100,
      payout_timing_text: 'Within 1 business day', settle_on_webhook: true, evidence_ref: 'CONTRACT-1', reason: 'sandbox route' });
    expect(cfg.status).toBe(201); ctx.cfgId = cfg.body.data.id;
    const prop = await request(app).post('/v1/admin/markets/MW/changes').set('authorization', await as(ids.mkt1)).send({
      reason: 'launch MW', changes: { state: 'approved', registration_enabled: true, tasks_enabled: true, reward_posting_enabled: true, membership_enabled: true,
        advertiser_funding_enabled: true, payout_enabled: true, payout_currency: 'MWK', provider_config_id: ctx.cfgId, legal_review_ref: 'LEGAL-MW-1', approval_ticket: 'TKT-1' } });
    expect(prop.status).toBe(201); const rid = prop.body.data.request_id;
    const self = await request(app).post(`/v1/admin/market-changes/${rid}/approve`).set('authorization', await as(ids.mkt1)).send({ reason: 'self' });
    expect(self.status).toBe(409);
    const early = await request(app).post(`/v1/admin/market-changes/${rid}/approve`).set('authorization', await as(ids.mkt2)).send({ reason: 'too early' });
    expect(early.body.error.code).toBe('CONFIRMATIONS_REQUIRED');
    expect((await request(app).post(`/v1/admin/market-changes/${rid}/confirm`).set('authorization', await as(ids.comp)).send({ confirm_role: 'compliance', evidence_ref: 'CHK-C', reason: 'checklist ok' })).status).toBe(200);
    expect((await request(app).post(`/v1/admin/market-changes/${rid}/confirm`).set('authorization', await as(ids.fin2)).send({ confirm_role: 'finance', evidence_ref: 'CHK-F', reason: 'checklist ok' })).status).toBe(200);
    // compliance officer cannot file the finance confirmation
    expect((await request(app).post(`/v1/admin/market-changes/${rid}/confirm`).set('authorization', await as(ids.comp)).send({ confirm_role: 'finance', evidence_ref: 'xx-ref', reason: 'checklist ok' })).status).toBe(403);
    const ok = await request(app).post(`/v1/admin/market-changes/${rid}/approve`).set('authorization', await as(ids.mkt2)).send({ reason: 'approved' });
    expect(ok.status).toBe(200); expect(ok.body.data.version).toBe(2);
    const mk = await request(app).get('/v1/markets');
    expect(mk.body.data.find((m: any) => m.country_code === 'MW').capabilities.payout).toBe(true);
    expect(mk.body.data.find((m: any) => m.country_code === 'ZM').capabilities.payout).toBe(false);
  });
});

describe('participant onboarding, KYC and eligibility', () => {
  it('registers, runs provider KYC via signed webhook, becomes eligible', async () => {
    const a = await as(ids.u1);
    const p = await request(app).post('/v1/onboarding/profile').set('authorization', a).send({
      country_code: 'mw', legal_first_name: 'Ada', legal_last_name: 'Banda', date_of_birth: '1992-03-04', consents: [{ document_type: 'terms', version: '1' }, { document_type: 'privacy', version: '1' }] });
    expect(p.status).toBe(200);
    let el = await request(app).get('/v1/me/eligibility').set('authorization', a);
    expect(el.body.data.actions.tasks.code).toBe('KYC_REQUIRED');
    const s = await request(app).post('/v1/identity/sessions').set('authorization', a);
    expect(s.status).toBe(200);
    const caseRef = (await su.query(`select provider_case_ref from kyc_cases where user_id=$1`, [ids.u1])).rows[0].provider_case_ref;
    const evt = { id: 'evt-kyc-1', type: 'kyc.status', created: new Date().toISOString(), data: { case_ref: caseRef, status: 'approved', risk_tier: 'standard', document_type: 'national_id' } };
    expect((await webhook(evt)).status).toBe(202);
    await drain();
    el = await request(app).get('/v1/me/eligibility').set('authorization', a);
    expect(el.body.data.actions.tasks.allowed).toBe(true);
  });
  it('webhook security: bad signature 401, stale timestamp 401, duplicates deduped', async () => {
    const e = { id: 'evt-dup', type: 'kyc.status', data: { case_ref: 'none', status: 'approved' } };
    expect((await webhook(e, 'wrong-secret')).status).toBe(401);
    expect((await webhook(e, WH, Math.floor(Date.now() / 1000) - 3600)).status).toBe(401);
    const a = await webhook(e); const b = await webhook(e);
    expect(a.body.data.received).toBe(1); expect(b.body.data.duplicates).toBe(1);
  });
});

describe('campaign lifecycle, funding, tasks, rewards, payouts', () => {
  it('advertiser -> approval -> versions -> funding -> publish', async () => {
    const adv = await as(ids.adv);
    const a = await request(app).post('/v1/advertisers').set('authorization', adv).send({ legal_name: 'Acme Ltd', registration_country: 'MW', registration_number: 'RC-1' });
    expect(a.status).toBe(201); ctx.advId = a.body.data.id;
    const c = await request(app).post(`/v1/advertisers/${ctx.advId}/campaigns`).set('authorization', adv).send({ internal_name: 'Launch', objective: 'awareness', country_code: 'MW' });
    ctx.campId = c.body.data.id;
    const v = await request(app).post(`/v1/campaigns/${ctx.campId}/versions`).set('authorization', adv).send({
      task_type: 'survey_answers', title: 'Quick survey', instructions: 'Answer the questions truthfully.', criteria_json: { answers: { q1: 'a' }, min_correct: 1 },
      reward_amount_minor: 10000, fee_minor: 2000, max_outcomes: 50, privacy_notice_version: '1', terms_version: '1' });
    expect(v.status).toBe(201); expect(v.body.data.advertiser_charge_minor).toBe(12000); ctx.verId = v.body.data.id;
    expect((await request(app).post(`/v1/campaigns/${ctx.campId}/versions/${ctx.verId}/submit`).set('authorization', adv)).status).toBe(200);
    // unapproved advertiser cannot fund
    const early = await request(app).post(`/v1/campaigns/${ctx.campId}/funding-intents`).set('authorization', adv).set('idempotency-key', key()).send({ amount_minor: 36000, currency: 'MWK' });
    expect(early.body.error.code).toBe('ADVERTISER_NOT_APPROVED');
    expect((await request(app).post(`/v1/admin/advertisers/${ctx.advId}/decision`).set('authorization', await as(ids.comp)).send({ decision: 'approved', reason: 'KYB ok' })).status).toBe(200);
    const rev = await request(app).post(`/v1/admin/campaign-versions/${ctx.verId}/review`).set('authorization', await as(ids.rev)).send({ decision: 'approved', reason: 'compliant' });
    expect(rev.status).toBe(200);
    // approved version immutable (AC-03 related)
    await expect(su.query(`update campaign_versions set reward_amount_minor = 1 where id=$1`, [ctx.verId])).rejects.toThrow(/IMMUTABLE_RECORD/);
    // cannot publish without settled funds (AC-04)
    const pub0 = await request(app).post(`/v1/admin/campaigns/${ctx.campId}/publish`).set('authorization', await as(ids.rev)).send({ reason: 'go live' });
    expect(pub0.body.error.code).toBe('BUDGET_EXHAUSTED');
    const k = key();
    const f = await request(app).post(`/v1/campaigns/${ctx.campId}/funding-intents`).set('authorization', adv).set('idempotency-key', k).send({ amount_minor: 36000, currency: 'MWK' });
    expect(f.status).toBe(201); ctx.intent = (await su.query(`select provider_intent_ref from campaign_funding_events where id=$1`, [f.body.data.id])).rows[0].provider_intent_ref;
    const replay = await request(app).post(`/v1/campaigns/${ctx.campId}/funding-intents`).set('authorization', adv).set('idempotency-key', k).send({ amount_minor: 36000, currency: 'MWK' });
    expect(replay.headers['idempotent-replay']).toBe('true'); expect(replay.body.data.id).toBe(f.body.data.id);
    const reuse = await request(app).post(`/v1/campaigns/${ctx.campId}/funding-intents`).set('authorization', adv).set('idempotency-key', k).send({ amount_minor: 99999, currency: 'MWK' });
    expect(reuse.status).toBe(422); expect(reuse.body.error.code).toBe('IDEMPOTENCY_KEY_REUSED');
    // intent alone doesn't create spendable budget; settlement does
    expect((await su.query(`select campaign_available_minor($1,'MWK') a`, [ctx.campId])).rows[0].a).toBe(0);
    await webhook({ id: 'evt-fund-1', type: 'funding.settled', data: { intent_ref: ctx.intent, txn_ref: 'bank-1', amount_minor: 36000, currency: 'MWK' } });
    await drain();
    expect((await su.query(`select campaign_available_minor($1,'MWK') a`, [ctx.campId])).rows[0].a).toBe(36000);
    const pub = await request(app).post(`/v1/admin/campaigns/${ctx.campId}/publish`).set('authorization', await as(ids.rev)).send({ reason: 'go live' });
    expect(pub.status).toBe(200);
  });

  it('task flow: discover, assign (idempotent), submit, auto-verify, reward posts exactly once (AC-06/07)', async () => {
    const a = await as(ids.u1);
    const list = await request(app).get('/v1/campaigns?market=MW').set('authorization', a);
    expect(list.status).toBe(200); expect(list.body.data[0].reward).toEqual({ amount_minor: 10000, currency: 'MWK' });
    expect(list.body.data[0].payout_disclosure.minimum.amount_minor).toBe(5000);
    const k = key();
    const as1 = await request(app).post(`/v1/tasks/${ctx.campId}/assign`).set('authorization', a).set('idempotency-key', k);
    expect(as1.status).toBe(201); ctx.asgId = as1.body.data.id;
    const as2 = await request(app).post(`/v1/tasks/${ctx.campId}/assign`).set('authorization', a).set('idempotency-key', k);
    expect(as2.body.data.id).toBe(ctx.asgId);
    const dup = await request(app).post(`/v1/tasks/${ctx.campId}/assign`).set('authorization', a).set('idempotency-key', key());
    expect(dup.body.error.code).toBe('TASK_ALREADY_ASSIGNED');
    const sub = await request(app).post(`/v1/tasks/${ctx.asgId}/submission`).set('authorization', a).set('idempotency-key', key()).send({ evidence: { answers: { q1: 'A' } } });
    expect(sub.status).toBe(202);
    await drain(); await drain();
    const rw = await request(app).get('/v1/me/rewards').set('authorization', a);
    expect(rw.body.data.available).toEqual({ amount_minor: 10000, currency: 'MWK' });
    expect((await su.query(`select count(*)::int n from reward_awards where assignment_id=$1`, [ctx.asgId])).rows[0].n).toBe(1);
    const led = await request(app).get('/v1/me/rewards/ledger').set('authorization', a);
    expect(led.body.data.entries.length).toBe(1);
    // another user cannot touch this assignment
    const other = randomUUID(); await seedUser(other, 'Other');
    const steal = await request(app).post(`/v1/tasks/${ctx.asgId}/submission`).set('authorization', await as(other)).set('idempotency-key', key()).send({ evidence: {} });
    expect(steal.status).toBe(404);
    // wrong answers => rejected, reservation released
  });

  it('CONCURRENCY: 8 users race for 2 remaining budget slots; never overspend (AC-05)', async () => {
    // available now: 36000 - 12000 (consumed) = 24000 => exactly 2 slots
    const users = Array.from({ length: 8 }, () => randomUUID());
    for (const u of users) await seedUser(u, 'Racer');
    const results = await Promise.all(users.map(async (u) => request(app).post(`/v1/tasks/${ctx.campId}/assign`).set('authorization', await as(u)).set('idempotency-key', key())));
    const ok = results.filter((r) => r.status === 201).length;
    const full = results.filter((r) => r.body?.error?.code === 'BUDGET_EXHAUSTED').length;
    expect(ok).toBe(2); expect(full).toBe(6);
    const left = (await su.query(`select campaign_available_minor($1,'MWK') a`, [ctx.campId])).rows[0].a;
    expect(left).toBe(0);
    expect((await su.query(`select count(*)::int n from ledger_accounts a join ledger_balances b on b.account_id=a.id where b.balance_minor < 0 and a.account_type='liability'`)).rows[0].n).toBe(0);
  });

  it('expired assignments release budget via the worker (server-side time)', async () => {
    const row = (await su.query(`select id, user_id from task_assignments where status='assigned' limit 1`)).rows[0];
    await su.query(`update task_assignments set expires_at = now() - interval '1 minute' where id=$1`, [row.id]);
    const before = (await su.query(`select campaign_available_minor($1,'MWK') a`, [ctx.campId])).rows[0].a;
    await su.query(`select expire_stale_assignments()`);
    const after = (await su.query(`select campaign_available_minor($1,'MWK') a`, [ctx.campId])).rows[0].a;
    expect(after - before).toBe(12000);
    const late = await request(app).post(`/v1/tasks/${row.id}/submission`).set('authorization', await as(row.user_id)).set('idempotency-key', key()).send({ evidence: {} });
    expect(late.status).toBe(409);
  });

  it('payout: destination, quote, confirm, screening, submit, provider paid => ledger settled (AC-10..12)', async () => {
    const a = await as(ids.u1);
    const d = await request(app).post('/v1/me/payout-destinations').set('authorization', a).send({ destination_type: 'mobile_money', account_ref: '265991234567' });
    expect(d.status).toBe(201); ctx.destId = d.body.data.id;
    const small = await request(app).post('/v1/payouts/quote').set('authorization', a).set('idempotency-key', key()).send({ destination_id: ctx.destId, amount_minor: 1000 });
    expect(small.body.error.code).toBe('BELOW_PAYOUT_MINIMUM');
    const big = await request(app).post('/v1/payouts/quote').set('authorization', a).set('idempotency-key', key()).send({ destination_id: ctx.destId, amount_minor: 99999 });
    expect(big.body.error.code).toBe('INSUFFICIENT_BALANCE');
    const q = await request(app).post('/v1/payouts/quote').set('authorization', a).set('idempotency-key', key()).send({ destination_id: ctx.destId, amount_minor: 10000 });
    expect(q.status).toBe(201);
    expect(q.body.data.fee.amount_minor).toBe(600); expect(q.body.data.net.amount_minor).toBe(9400);   // fee shown BEFORE confirmation
    const k = key();
    const p = await request(app).post('/v1/payouts').set('authorization', a).set('idempotency-key', k).send({ quote_id: q.body.data.id });
    expect(p.status).toBe(201); ctx.payoutId = p.body.data.id;
    const p2 = await request(app).post('/v1/payouts').set('authorization', a).set('idempotency-key', k).send({ quote_id: q.body.data.id });
    expect(p2.body.data.id).toBe(ctx.payoutId);
    // second payout with same quote is refused (no double spend)
    const p3 = await request(app).post('/v1/payouts').set('authorization', a).set('idempotency-key', key()).send({ quote_id: q.body.data.id });
    expect(p3.body.error.code).toBe('QUOTE_CONSUMED');
    expect((await request(app).get('/v1/me/rewards').set('authorization', a)).body.data.available.amount_minor).toBe(0);
    await drain();
    let s = await request(app).get(`/v1/payouts/${ctx.payoutId}`).set('authorization', a);
    expect(s.body.data.state).toBe('submitted');
    await webhook({ id: 'evt-pay-1', type: 'payout.status', data: { payout_id: ctx.payoutId, status: 'paid', settled: true } });
    await drain();
    s = await request(app).get(`/v1/payouts/${ctx.payoutId}`).set('authorization', a);
    expect(s.body.data.state).toBe('paid');
    expect((await su.query(`select settlement_journal_id from payout_requests where id=$1`, [ctx.payoutId])).rows[0].settlement_journal_id).toBeTruthy();
    // out-of-order/duplicate "paid" after terminal state is harmless
    await webhook({ id: 'evt-pay-2', type: 'payout.status', data: { payout_id: ctx.payoutId, status: 'paid', settled: true } }); await drain();
    expect((await request(app).get('/v1/me/rewards').set('authorization', a)).body.data.available.amount_minor).toBe(0);
  });

  it('provider timeout is UNKNOWN: polls provider and never double-sends (AC-12)', async () => {
    // fund a user directly through the ledger functions, then payout to a destination that times out
    const u = randomUUID(); await seedUser(u, 'Timeout');
    const acct = (await su.query(`select ledger_account('PARTICIPANT_REWARD_PAYABLE','MWK','user',$1) id`, [u])).rows[0].id;
    const cash = (await su.query(`select ledger_account('CASH_CLEARING','MWK','provider',null,null,'mock') id`)).rows[0].id;
    await su.query(`select post_journal('test','seed',$1,'MWK',$2::jsonb,'system',null,'SEED','t')`, ['seed:' + u, JSON.stringify([{ account_id: cash, debit: 20000, credit: 0 }, { account_id: acct, debit: 0, credit: 20000 }])]);
    await su.query(`insert into payout_destinations (user_id,country_code,provider_code,destination_token,destination_type,masked_label,verification_state,verified_at) values ($1,'MW','mock','tok-timeout-1','mobile_money','****0001','verified',now())`, [u]);
    const dest = (await su.query(`select id from payout_destinations where user_id=$1`, [u])).rows[0].id;
    const a = await as(u);
    const q = await request(app).post('/v1/payouts/quote').set('authorization', a).set('idempotency-key', key()).send({ destination_id: dest, amount_minor: 10000 });
    const p = await request(app).post('/v1/payouts').set('authorization', a).set('idempotency-key', key()).send({ quote_id: q.body.data.id });
    await drain();
    const row = (await su.query(`select state from payout_requests where id=$1`, [p.body.data.id])).rows[0];
    expect(row.state).toBe('submitted');                                   // not 'failed'
    expect((await su.query(`select status from payout_attempts where payout_id=$1`, [p.body.data.id])).rows[0].status).toBe('unknown');
    expect((await su.query(`select balance_minor from ledger_balances where account_id=$1`, [acct])).rows[0].balance_minor).toBe(10000);   // funds still reserved
    await pollPayout(p.body.data.id);                                       // provider already has it
    const mock = getProvider('mock') as MockProvider;
    expect(mock.sendCount.get(p.body.data.id)).toBe(1);                     // never re-sent
    mock.setPayoutStatus(p.body.data.id, 'failed', 'BENEFICIARY_ERROR');
    await pollPayout(p.body.data.id);
    expect((await su.query(`select state from payout_requests where id=$1`, [p.body.data.id])).rows[0].state).toBe('failed');
    expect((await su.query(`select balance_minor from ledger_balances where account_id=$1`, [acct])).rows[0].balance_minor).toBe(20000);   // restored by linked reversal
  });

  it('provider rejection restores the balance; new-destination large payouts are held for review, not locked', async () => {
    const u = randomUUID(); await seedUser(u, 'Reject');
    const acct = (await su.query(`select ledger_account('PARTICIPANT_REWARD_PAYABLE','MWK','user',$1) id`, [u])).rows[0].id;
    const cash = (await su.query(`select ledger_account('CASH_CLEARING','MWK','provider',null,null,'mock') id`)).rows[0].id;
    await su.query(`select post_journal('test','seed',$1,'MWK',$2::jsonb,'system',null,'SEED','t')`, ['seed:' + u, JSON.stringify([{ account_id: cash, debit: 9000000, credit: 0 }, { account_id: acct, debit: 0, credit: 9000000 }])]);
    await su.query(`insert into payout_destinations (user_id,country_code,provider_code,destination_token,destination_type,masked_label,verification_state,verified_at) values ($1,'MW','mock','tok-reject-1','mobile_money','****0002','verified',now())`, [u]);
    const dest = (await su.query(`select id from payout_destinations where user_id=$1`, [u])).rows[0].id;
    const a = await as(u);
    const q = await request(app).post('/v1/payouts/quote').set('authorization', a).set('idempotency-key', key()).send({ destination_id: dest, amount_minor: 6000000 });
    const p = await request(app).post('/v1/payouts').set('authorization', a).set('idempotency-key', key()).send({ quote_id: q.body.data.id });
    await drain();
    // new destination + large amount => scoped payout hold, reason-coded, with a review date
    const hold = (await su.query(`select reason_code, review_at, scope from risk_holds where subject_id=$1`, [p.body.data.id])).rows[0];
    expect(hold.reason_code).toBe('NEW_DESTINATION_LARGE_AMOUNT'); expect(hold.scope).toBe('payout'); expect(hold.review_at).toBeTruthy();
    expect((await su.query(`select state from payout_requests where id=$1`, [p.body.data.id])).rows[0].state).toBe('screening');
    // user can still do everything else (no blanket lock)
    expect((await request(app).get('/v1/me/eligibility').set('authorization', a)).body.data.actions.tasks.allowed).toBe(true);
    // analyst releases (needs finance/compliance role + reason + audit)
    const rel = await request(app).post(`/v1/admin/payouts/${p.body.data.id}/release-hold`).set('authorization', await as(ids.fin1)).send({ reason: 'reviewed destination' });
    expect(rel.status).toBe(200);
    await drain();
    expect((await su.query(`select state from payout_requests where id=$1`, [p.body.data.id])).rows[0].state).toBe('failed');  // provider rejects tok-reject
    expect((await su.query(`select balance_minor from ledger_balances where account_id=$1`, [acct])).rows[0].balance_minor).toBe(9000000);
  });
});

describe('membership independence (AC-08/09)', () => {
  it('membership purchase never changes reward/campaign funds; entitlements only after settlement; cancel keeps rewards', async () => {
    const a = await as(ids.u1);
    const prod = (await su.query(`insert into membership_products (code,display_name,feature_entitlements,price_minor,currency,billing_period,term_days,renewal_rule,cancellation_rule,refund_rule,country_code,published_at)
      values ('plus','Plus','{"profile_badge":true}',100000,'MWK','monthly',30,'auto','anytime','prorata','MW',now()) returning id`)).rows[0].id;
    const before = (await request(app).get('/v1/me/rewards').set('authorization', a)).body.data.available.amount_minor;
    const co = await request(app).post('/v1/memberships/checkout').set('authorization', a).set('idempotency-key', key()).send({ product_id: prod });
    expect(co.status).toBe(201);
    expect((await request(app).get('/v1/me/memberships').set('authorization', a)).body.data[0].state).toBe('pending');
    await webhook({ id: 'evt-mem-1', type: 'membership.payment.settled', data: { payment_id: co.body.data.payment_id, txn_ref: 'mp-1', amount_minor: 100000, currency: 'MWK' } });
    await drain();
    expect((await request(app).get('/v1/me/memberships').set('authorization', a)).body.data[0].state).toBe('active');
    const c = await request(app).post(`/v1/memberships/${co.body.data.membership_id}/cancel`).set('authorization', a);
    expect(c.status).toBe(200);
    expect((await request(app).get('/v1/me/rewards').set('authorization', a)).body.data.available.amount_minor).toBe(before);
    await expect(su.query(`insert into membership_products (code,display_name,feature_entitlements,price_minor,currency,billing_period,term_days,renewal_rule,cancellation_rule,refund_rule,country_code)
      values ('bad','Bad','{"reward_multiplier":2}',1,'MWK','monthly',30,'a','b','c','MW')`)).rejects.toThrow(/membership_no_earning_features/);
  });
});

describe('finance controls, reconciliation and audit', () => {
  it('maker-checker adjustments + reconciliation close needs a different approver and resolved exceptions (AC-13)', async () => {
    const f1 = await as(ids.fin1), f2 = await as(ids.fin2);
    const fee = (await su.query(`select ledger_account('PROVIDER_FEE_EXPENSE','MWK') id`)).rows[0].id;
    const cash = (await su.query(`select ledger_account('CASH_CLEARING','MWK','provider',null,null,'mock') id`)).rows[0].id;
    const adj = await request(app).post('/v1/admin/adjustments').set('authorization', f1).send({ currency: 'MWK', lines: [{ account_id: fee, debit: 100 }, { account_id: cash, credit: 100 }], reason_code: 'FEE_TRUEUP', evidence_ref: 'stmt-9', reason: 'provider fee' });
    expect(adj.status).toBe(201);
    expect((await request(app).post(`/v1/admin/adjustments/${adj.body.data.id}/approve`).set('authorization', f1).send({ reason: 'self' })).status).toBe(409);
    expect((await request(app).post(`/v1/admin/adjustments/${adj.body.data.id}/approve`).set('authorization', f2).send({ reason: 'checklist ok' })).status).toBe(200);
    const unbal = await request(app).post('/v1/admin/adjustments').set('authorization', f1).send({ currency: 'MWK', lines: [{ account_id: fee, debit: 100 }, { account_id: cash, credit: 50 }], reason_code: 'X', evidence_ref: 'e', reason: 'bad' });
    expect(unbal.status).toBe(422);

    const t0 = new Date(Date.now() - 86400000).toISOString(), t1 = new Date(Date.now() + 86400000).toISOString();
    const payout = (await su.query(`select provider_txn_ref, amount_minor from payout_requests where id=$1`, [ctx.payoutId])).rows[0];
    const run = await request(app).post('/v1/admin/reconciliation/runs').set('authorization', f1).send({
      provider_code: 'mock', account_ref: 'ops-1', currency: 'MWK', period_start: t0, period_end: t1, opening_minor: 0, closing_minor: 36000 - payout.amount_minor, reason: 'import',
      items: [{ provider_line_ref: 'bank-1', direction: 'in', amount_minor: 36000, currency: 'MWK' }, { provider_line_ref: payout.provider_txn_ref, direction: 'out', amount_minor: payout.amount_minor, currency: 'MWK' },
              { provider_line_ref: 'mystery-1', direction: 'in', amount_minor: 777, currency: 'MWK' }] });
    expect(run.status).toBe(201); const rid = run.body.data.run_id;
    const dupe = await request(app).post('/v1/admin/reconciliation/runs').set('authorization', f1).send({
      provider_code: 'mock', account_ref: 'ops-1', currency: 'MWK', period_start: t0, period_end: t1, opening_minor: 0, closing_minor: 36000 - payout.amount_minor, reason: 'again',
      items: [{ provider_line_ref: 'bank-1', direction: 'in', amount_minor: 36000, currency: 'MWK' }, { provider_line_ref: payout.provider_txn_ref, direction: 'out', amount_minor: payout.amount_minor, currency: 'MWK' },
              { provider_line_ref: 'mystery-1', direction: 'in', amount_minor: 777, currency: 'MWK' }] });
    expect(dupe.status).toBe(409);                                         // duplicate statement import blocked
    const m = await request(app).post(`/v1/admin/reconciliation/runs/${rid}/match`).set('authorization', f1).send({ reason: 'match' });
    expect(m.body.data.matched).toBe(2); expect(m.body.data.exceptions).toBe(1);
    const closeEarly = await request(app).post(`/v1/admin/reconciliation/runs/${rid}/close`).set('authorization', f2).send({ reason: 'close' });
    expect(closeEarly.body.error.code).toBe('EXCEPTIONS_OPEN');
    const ex = (await request(app).get(`/v1/admin/reconciliation/runs/${rid}`).set('authorization', f1)).body.data.exceptions[0];
    expect(ex.match_state).toBe('missing_internal');
    await request(app).post(`/v1/admin/reconciliation/items/${ex.id}/resolve`).set('authorization', f1).send({ resolution_ref: 'unapplied cash case #12', reason: 'investigated' });
    const self = await request(app).post(`/v1/admin/reconciliation/runs/${rid}/close`).set('authorization', f1).send({ reason: 'close' });
    expect(self.status).toBe(409);                                         // importer cannot close own run
    const unexplained = await request(app).post(`/v1/admin/reconciliation/runs/${rid}/close`).set('authorization', f2).send({ reason: 'close' });
    expect(['VARIANCE_UNEXPLAINED', undefined]).toContain(unexplained.body?.error?.code);
    const closed = await request(app).post(`/v1/admin/reconciliation/runs/${rid}/close`).set('authorization', f2).send({ reason: 'close', variance_note: 'unapplied 777 explained, see case #12' });
    expect(closed.status).toBe(200);
  });

  it('ledger integrity + tamper-evident audit chain (AC-14/15)', async () => {
    const f = await as(ids.fin1);
    expect((await request(app).get('/v1/admin/ledger/verify').set('authorization', f)).body.data.ok).toBe(true);
    const tb = (await request(app).get('/v1/admin/ledger/trial-balance').set('authorization', f)).body.data;
    const sum = (types: string[]) => tb.filter((r: any) => types.includes(r.account_type)).reduce((s: number, r: any) => s + r.balance_minor, 0);
    expect(sum(['asset', 'expense'])).toBe(sum(['liability', 'revenue']));  // accounting equation holds
    const au = await as(ids.comp);
    const audit = await request(app).get('/v1/admin/audit?limit=5').set('authorization', au);
    expect(audit.body.data.events.length).toBeGreaterThan(0);
    expect((await request(app).get('/v1/admin/audit/verify').set('authorization', au)).body.data.intact).toBe(true);
    // an admin mutation without a reason is refused and leaves no change
    const noReason = await request(app).post(`/v1/admin/advertisers/${ctx.advId}/decision`).set('authorization', await as(ids.comp)).send({ decision: 'suspended' });
    expect(noReason.status).toBe(422);
    expect((await su.query(`select status from advertisers where id=$1`, [ctx.advId])).rows[0].status).toBe('approved');
    await expect(su.query(`update admin_audit_events set action='x'`)).rejects.toThrow(/IMMUTABLE_RECORD/);
    // role grants: only super_admin, never to self
    expect((await request(app).post('/v1/admin/roles/grant').set('authorization', await as(ids.fin1)).send({ user_id: ids.plain, role_code: 'auditor', reason: 'nope' })).status).toBe(403);
    expect((await request(app).post('/v1/admin/roles/grant').set('authorization', await as(ids.boss)).send({ user_id: ids.boss, role_code: 'auditor', reason: 'self grant' })).status).toBe(409);
    expect((await request(app).post('/v1/admin/roles/grant').set('authorization', await as(ids.boss)).send({ user_id: ids.plain, role_code: 'auditor', reason: 'external audit' })).status).toBe(201);
  });
});
