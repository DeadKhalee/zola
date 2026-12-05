import { Router } from 'express';
import { z } from 'zod';
import { randomBytes, randomUUID } from 'crypto';
import { q, tx } from '../db';
import { AppError } from '../errors';
import { requireAuth } from '../middleware/auth';
import { decodeCursor, encodeCursor, h, idem, pageSize } from '../lib/http';
import { canonicalJson, sha256 } from '../lib/crypto';
import { getProvider, mustProvider } from '../providers';
import { decryptIdentityNumber, encryptIdentityNumber } from '../lib/identity_encryption';
import { LOCAL_DEMO_CAMPAIGNS } from '../services/demo_campaigns';

export const user = Router();

// ---------------------------------------------------------------- markets (public)
// All countries are visible; only approved markets expose capability = true (FR-01).
user.get('/markets', h(async () => {
  const r = await q(`select country_code, name, region, calling_code, state, registration_enabled, tasks_enabled, membership_enabled,
                            advertiser_funding_enabled, payout_enabled, payout_currency from market_public order by name`);
  return r.rows.map((m) => ({
    country_code: m.country_code, name: m.name, region: m.region, calling_code: m.calling_code, payout_currency: m.payout_currency,
    status: m.state === 'approved' ? 'available' : m.state === 'suspended' ? 'suspended' : 'unavailable',
    capabilities: { registration: m.registration_enabled, tasks: m.tasks_enabled, membership: m.membership_enabled, advertiser_funding: m.advertiser_funding_enabled, payout: m.payout_enabled },
  }));
}));

// ---------------------------------------------------------------- onboarding
const profileBody = z.object({
  country_code: z.string().length(2).transform((s) => s.toUpperCase()),
  legal_first_name: z.string().trim().min(1).max(80),
  legal_last_name: z.string().trim().min(1).max(80),
  display_name: z.string().trim().min(1).max(60).optional(),
  date_of_birth: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
  phone_e164: z.string().regex(/^\+[1-9]\d{6,14}$/).optional(),
  referral_code: z.string().trim().regex(/^[A-Fa-f0-9]{16}$/).transform((s) => s.toUpperCase()).optional(),
  locale: z.string().max(10).default('en'),
  timezone: z.string().max(40).default('UTC'),
  consents: z.array(z.object({ document_type: z.enum(['terms', 'privacy', 'rewards_terms']), version: z.string().max(20) })).min(1),
});

user.post('/onboarding/profile', requireAuth, h(async (req) => {
  const b = profileBody.parse(req.body);
  const uid = req.auth!.userId;
  return tx(async (c) => {
    const country = (await c.query(`select code from countries where code=$1 and active_in_directory`, [b.country_code])).rows[0];
    if (!country) throw new AppError('COUNTRY_UNKNOWN', 422, 'Unknown country.');
    const ok = (await c.query(`select market_capability($1,'registration') ok`, [b.country_code])).rows[0].ok;
    if (!ok) throw new AppError('MARKET_REGISTRATION_DISABLED', 403, 'Registration is not currently available for this country.');
    await c.query(`select pg_advisory_xact_lock(hashtextextended($1,0))`, [uid]);
    const existing = (await c.query(`select country_code from profiles where user_id=$1 for update`, [uid])).rows[0];
    let referralCodeId: string | undefined;
    if (b.referral_code) {
      if (existing) {
        const linked = (await c.query(
          `select rc.code from referral_attributions ra join referral_codes rc on rc.id=ra.referral_code_id where ra.referred_user_id=$1`, [uid])).rows[0];
        if (!linked || linked.code !== b.referral_code) {
          throw new AppError('REFERRAL_CODE_LOCKED', 409, 'A referral code can only be added during initial account setup.');
        }
      } else {
        const program = (await c.query(
          `select 1 from referral_programs where country_code=$1 and state='active' and effective_from <= now() and (effective_to is null or effective_to > now()) limit 1`,
          [b.country_code])).rowCount;
        if (!program) throw new AppError('REFERRAL_PROGRAM_UNAVAILABLE', 403, 'Referrals are not currently available in this country.');
        const code = (await c.query(
          `select rc.id, rc.owner_user_id, p.country_code from referral_codes rc join profiles p on p.user_id=rc.owner_user_id where rc.code=$1 and rc.active`,
          [b.referral_code])).rows[0];
        if (!code) throw new AppError('REFERRAL_CODE_INVALID', 422, 'That referral code is not valid. Check the code and try again.');
        if (code.owner_user_id === uid) throw new AppError('SELF_REFERRAL', 422, 'You cannot use your own referral code.');
        if (code.country_code !== b.country_code) throw new AppError('REFERRAL_MARKET_MISMATCH', 422, 'The referral code is not available in your selected country.');
        referralCodeId = code.id;
      }
    }
    if (existing && existing.country_code !== b.country_code) {
      const liabilities = (await c.query(`select 1 from ledger_lines where owner_type='user' and owner_id=$1 limit 1`, [uid])).rowCount;
      if (liabilities) throw new AppError('COUNTRY_CHANGE_REVIEW', 409, 'Changing country requires a support review because you have earned rewards. Please contact support.');
    }
    await c.query(
      `insert into profiles (user_id, country_code, legal_first_name, legal_last_name, display_name, date_of_birth, phone_e164, locale, timezone, email_verified_at)
       values ($1,$2,$3,$4,$5,$6,$7,$8,$9,(select email_confirmed_at from auth.users where id=$1))
       on conflict (user_id) do update set country_code=excluded.country_code, legal_first_name=excluded.legal_first_name,
         legal_last_name=excluded.legal_last_name, display_name=excluded.display_name, date_of_birth=excluded.date_of_birth,
         phone_e164=excluded.phone_e164, locale=excluded.locale, timezone=excluded.timezone,
         email_verified_at=(select email_confirmed_at from auth.users where id=$1)`,
      [uid, b.country_code, b.legal_first_name, b.legal_last_name, b.display_name ?? b.legal_first_name, b.date_of_birth, b.phone_e164 ?? null, b.locale, b.timezone]);
    if (referralCodeId) {
      const referrer = (await c.query(`select owner_user_id from referral_codes where id=$1`, [referralCodeId])).rows[0].owner_user_id;
      await c.query(`insert into referral_attributions (referred_user_id, referrer_user_id, referral_code_id, country_code) values ($1,$2,$3,$4)`,
        [uid, referrer, referralCodeId, b.country_code]);
    }
    for (const k of b.consents) {
      await c.query(
        `insert into user_consents (user_id, document_type, version, locale, source, ip_hash)
         select $1,$2,$3,$4,'api',$5 where not exists (select 1 from user_consents where user_id=$1 and document_type=$2 and version=$3 and withdrawn_at is null)`,
        [uid, k.document_type, k.version, b.locale, sha256(req.ip ?? '')]);
    }
    return { user_id: uid, country_code: b.country_code };
  });
}));

const NEXT_STEP: Record<string, string> = {
  PROFILE_INCOMPLETE: 'Complete your profile.',
  EMAIL_UNVERIFIED: 'Verify your email address.',
  ACCOUNT_RESTRICTED: 'Contact support.',
  AGE_NOT_ELIGIBLE: 'This feature is not available to you.',
  KYC_REQUIRED: 'Complete identity verification.',
  RESTRICTED_BY_HOLD: 'A routine check is in progress. Contact support if this takes long.',
};

user.get('/me', requireAuth, h(async (req) => {
  const r = await q(`select user_id, country_code, legal_first_name, legal_last_name, display_name, date_of_birth, phone_e164, locale, timezone, account_state, created_at from profiles where user_id=$1`, [req.auth!.userId]);
  return { user_id: req.auth!.userId, email: req.auth!.email, profile: r.rows[0] ?? null };
}));

// ---------------------------------------------------------------- referrals (one level; first settled membership payment only)
user.get('/me/referrals', requireAuth, h(async (req) => {
  const uid = req.auth!.userId;
  const profile = (await q(`select country_code from profiles where user_id=$1`, [uid])).rows[0];
  if (!profile) throw new AppError('PROFILE_INCOMPLETE', 403, 'Complete account setup first.');
  const program = (await q(
    `select id, currency, commission_bps, reward_basis from referral_programs
      where country_code=$1 and state='active' and effective_from <= now() and (effective_to is null or effective_to > now())
      order by version desc limit 1`, [profile.country_code])).rows[0];
  let code: string | null = null;
  if (program) {
    code = (await q(`select code from referral_codes where owner_user_id=$1 and active=true`, [uid])).rows[0]?.code ?? null;
    if (!code) {
      for (let attempt = 0; attempt < 3 && !code; attempt++) {
        const created = (await q(
          `insert into referral_codes (owner_user_id, code)
           values ($1,$2) on conflict do nothing returning code`,
          [uid, randomBytes(8).toString('hex').toUpperCase()])).rows[0];
        code = created?.code ?? (await q(`select code from referral_codes where owner_user_id=$1 and active=true`, [uid])).rows[0]?.code ?? null;
      }
      if (!code) throw new AppError('REFERRAL_CODE_UNAVAILABLE', 503, 'Your referral code is temporarily unavailable. Please try again.');
    }
  }
  const totals = (await q(
    `select count(*)::int as referred_count, count(rc.id)::int as qualified_count
       from referral_attributions ra left join referral_commissions rc on rc.referred_user_id=ra.referred_user_id
      where ra.referrer_user_id=$1`, [uid])).rows[0];
  const earned = (await q(
    `select currency, sum(amount_minor)::bigint as amount_minor from referral_commissions
      where referrer_user_id=$1 group by currency order by currency`, [uid])).rows;
  const referrals = (await q(
    `select ra.attributed_at,
            case when rc.id is null then 'waiting_for_first_settled_membership_payment' else 'rewarded' end as status,
            rc.amount_minor, rc.currency, rc.credited_at
       from referral_attributions ra left join referral_commissions rc on rc.referred_user_id=ra.referred_user_id
      where ra.referrer_user_id=$1 order by ra.attributed_at desc limit 100`, [uid])).rows;
  return {
    referral_code: code,
    program: program ? { enabled: true, commission_bps: program.commission_bps, reward_basis: program.reward_basis, currency: program.currency } :
      { enabled: false, commission_bps: null, reward_basis: 'first_settled_membership_payment', currency: null },
    summary: { referred_count: totals.referred_count, qualified_count: totals.qualified_count, earned_by_currency: earned },
    referrals,
  };
}));
user.patch('/me/profile', requireAuth, h(async (req) => {
  const b = z.object({
    display_name: z.string().trim().min(1).max(60),
    phone_e164: z.string().trim().regex(/^\+[1-9]\d{6,14}$/).nullable(),
  }).parse(req.body);
  const r = await q(
    `update profiles set display_name=$2, phone_e164=$3 where user_id=$1
       returning display_name, phone_e164, locale, timezone`,
    [req.auth!.userId, b.display_name, b.phone_e164],
  );
  if (!r.rows[0]) throw new AppError('PROFILE_INCOMPLETE', 403, 'Complete your account setup first.');
  return r.rows[0];
}));

user.get('/me/eligibility', requireAuth, h(async (req) => {
  const uid = req.auth!.userId;
  const actions: Record<string, any> = {};
  for (const a of ['tasks', 'payout', 'membership']) {
    const code = (await q(`select user_gate_check($1,$2) code`, [uid, a])).rows[0].code as string | null;
    actions[a] = { allowed: code === null, code, next_step: code ? (NEXT_STEP[code] ?? 'Not currently available in your country.') : null };
  }
  const quota = (await q(`select * from task_quota_for_user($1)`, [uid])).rows[0];
  actions.tasks.daily_quota = quota ? {
    daily_limit: quota.daily_limit,
    used_today: quota.used_today,
    remaining_today: quota.remaining_today,
    resets_at: quota.resets_at,
    membership_name: quota.membership_name,
  } : null;
  const kyc = (await q(`select status, decision_reason_safe, expires_at, provider_code, next_review_at from kyc_cases where user_id=$1 order by created_at desc limit 1`, [uid])).rows[0];
  const configuredProvider = (await q(
    `select pc.provider_code from profiles p left join lateral market_current(p.country_code) m on true
       left join provider_configs pc on pc.id = m.provider_config_id where p.user_id=$1`,
    [uid],
  )).rows[0]?.provider_code as string | undefined;
  const identityProviderCode = (kyc?.provider_code ?? configuredProvider) as string | undefined;
  const verificationAvailable = true; // Manual identity intake does not require a third-party provider.
  return {
    actions,
    kyc: {
      status: kyc?.status ?? 'not_started',
      reason: kyc?.decision_reason_safe ?? null,
      expires_at: kyc?.expires_at ?? null,
      provider_code: identityProviderCode ?? null,
      next_review_at: kyc?.next_review_at ?? null,
      verification_available: verificationAvailable,
    },
  };
}));

const identityIntakeBody = z.object({
  address_line1: z.string().trim().min(3).max(160),
  address_line2: z.string().trim().max(160).optional(),
  city: z.string().trim().min(2).max(80),
  region: z.string().trim().min(2).max(80),
  postal_code: z.string().trim().max(24).optional(),
  phone_e164: z.string().trim().regex(/^\+[1-9]\d{6,14}$/),
  document_type: z.enum(['national_id', 'passport']),
  document_number: z.string().trim().min(5).max(40)
    .regex(/^[A-Za-z0-9][A-Za-z0-9 -]{3,38}[A-Za-z0-9]$/)
    .refine((value) => value.replace(/[^a-z0-9]/gi, '').length >= 5, 'Enter at least five letters or numbers.'),
});

user.post('/identity/submissions', requireAuth, h(async (req) => {
  const b = identityIntakeBody.parse(req.body);
  const uid = req.auth!.userId;
  return tx(async (c) => {
    const profile = (await c.query(
      `select country_code, date_of_birth,
              (date_of_birth <= current_date - interval '18 years') as age_eligible
         from profiles where user_id=$1 for update`,
      [uid],
    )).rows[0];
    if (!profile) throw new AppError('PROFILE_INCOMPLETE', 403, 'Complete your account setup first.');
    if (!profile.age_eligible) throw new AppError('AGE_NOT_ELIGIBLE', 403, 'You must be at least 18 to submit identity details.');
    const confirmed = (await c.query(
      `select email_confirmed_at is not null ok from auth.users where id=$1`,
      [uid],
    )).rows[0]?.ok;
    if (!confirmed) throw new AppError('EMAIL_UNVERIFIED', 403, 'Please verify your email address first.');

    const openCase = (await c.query(
      `select id, provider_code, status from kyc_cases
        where user_id=$1 and status in ('pending','more_information')
        order by created_at desc limit 1 for update`,
      [uid],
    )).rows[0];
    if (openCase && (openCase.provider_code !== 'manual_review' || openCase.status === 'pending')) {
      throw new AppError('IDENTITY_REVIEW_PENDING', 409, 'Your identity details are already being reviewed.');
    }

    const caseId = openCase?.id ?? randomUUID();
    const context = [uid, caseId, profile.country_code].join(':');
    const encrypted = encryptIdentityNumber(b.document_number, context);

    if (openCase) {
      await c.query(
        `update kyc_cases set status='pending', document_type=$2, decision_code=null,
           decision_reason_safe=null, reviewer_id=null, second_reviewer_id=null,
           next_review_at=now()+interval '3 minutes' where id=$1`,
        [caseId, b.document_type],
      );
    } else {
      await c.query(
        `insert into kyc_cases
           (id, user_id, country_code, provider_code, provider_case_ref, status, risk_tier, document_type, next_review_at)
         values ($1,$2,$3,'manual_review',$1,'pending','standard',$4,now()+interval '3 minutes')`,
        [caseId, uid, profile.country_code, b.document_type],
      );
    }

    await c.query(
      `insert into kyc_identity_intake
         (case_id, user_id, country_code, address_line1, address_line2, city, region, postal_code,
          phone_e164, document_type, document_number_ciphertext, document_number_iv,
          document_number_auth_tag, document_number_last4, document_number_fingerprint)
       values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)
       on conflict (case_id) do update set
         country_code=excluded.country_code, address_line1=excluded.address_line1,
         address_line2=excluded.address_line2, city=excluded.city, region=excluded.region,
         postal_code=excluded.postal_code, phone_e164=excluded.phone_e164,
         document_type=excluded.document_type,
         document_number_ciphertext=excluded.document_number_ciphertext,
         document_number_iv=excluded.document_number_iv,
         document_number_auth_tag=excluded.document_number_auth_tag,
         document_number_last4=excluded.document_number_last4,
         document_number_fingerprint=excluded.document_number_fingerprint,
         submitted_at=now()`,
      [caseId, uid, profile.country_code, b.address_line1, b.address_line2 ?? null,
        b.city, b.region, b.postal_code ?? null, b.phone_e164, b.document_type,
        encrypted.ciphertext, encrypted.iv, encrypted.authTag, encrypted.last4, encrypted.fingerprint],
    );
    await c.query(`update profiles set phone_e164=$2 where user_id=$1`, [uid, b.phone_e164]);
    const due = (await c.query(`select next_review_at from kyc_cases where id=$1`, [caseId])).rows[0];
    return { case_id: caseId, status: 'pending', review_target: '2–3 minutes', review_due_at: due.next_review_at };
  });
}));
// ---------------------------------------------------------------- identity (provider-led KYC)
user.post('/identity/sessions', requireAuth, h(async (req) => {
  const uid = req.auth!.userId;
  const p = (await q(`select country_code from profiles where user_id=$1`, [uid])).rows[0];
  if (!p) throw new AppError('PROFILE_INCOMPLETE', 403, 'Please complete your profile first.');
  const confirmed = (await q(`select email_confirmed_at is not null ok from auth.users where id=$1`, [uid])).rows[0]?.ok;
  if (!confirmed) throw new AppError('EMAIL_UNVERIFIED', 403, 'Please verify your email address first.');
  const open = (await q(`select provider_code, provider_case_ref from kyc_cases where user_id=$1 and status in ('pending','more_information') order by created_at desc limit 1`, [uid])).rows[0];
  const configuredProvider = (await q(
    `select pc.provider_code from profiles p left join lateral market_current(p.country_code) m on true
       left join provider_configs pc on pc.id = m.provider_config_id where p.user_id=$1`,
    [uid],
  )).rows[0]?.provider_code as string | undefined;
  const providerCode = open?.provider_code ?? configuredProvider ?? 'mock';
  const provider = getProvider(providerCode);
  if (!provider || provider.code === 'mock') {
    throw new AppError('IDENTITY_PROVIDER_UNAVAILABLE', 503, 'No approved identity provider is connected for this market yet.');
  }
  // Resume the existing provider case instead of silently creating an unlinked case.
  // The provider owns document collection and decides which documents are accepted.
  if (open) {
    if (!provider.resumeKycSession) {
      throw new AppError('IDENTITY_SESSION_RESUME_UNAVAILABLE', 503, 'Your current identity check cannot be resumed here. Please contact support before starting another check.');
    }
    const session = await provider.resumeKycSession({ userId: uid, countryCode: p.country_code, caseRef: open.provider_case_ref });
    if (!session.sessionUrl.startsWith('https://')) throw new AppError('IDENTITY_PROVIDER_RESPONSE_INVALID', 502, 'The identity provider returned an invalid secure session.');
    return { provider: provider.code, session_url: session.sessionUrl, status: 'pending' };
  }

  const s = await provider.createKycSession({ userId: uid, countryCode: p.country_code });
  if (!s.sessionUrl.startsWith('https://')) throw new AppError('IDENTITY_PROVIDER_RESPONSE_INVALID', 502, 'The identity provider returned an invalid secure session.');
  await q(`insert into kyc_cases (user_id, country_code, provider_code, provider_case_ref, status) values ($1,$2,$3,$4,'pending')`, [uid, p.country_code, provider.code, s.caseRef]);
  return { provider: provider.code, session_url: s.sessionUrl, status: 'pending' };
}));

// ---------------------------------------------------------------- payout destinations
user.get('/me/payout-destinations', requireAuth, h(async (req) => {
  const r = await q(`select id, provider_code, destination_type, masked_label, verification_state, status, verified_at from payout_destinations where user_id=$1 and status='active' order by created_at`, [req.auth!.userId]);
  return r.rows;
}));

user.post('/me/payout-destinations', requireAuth, h(async (req, res) => {
  const b = z.object({ destination_type: z.enum(['mobile_money', 'bank_account', 'wallet']), account_ref: z.string().min(5).max(40) }).parse(req.body);
  const uid = req.auth!.userId;
  const gate = (await q(`select user_gate_check($1,'payout') code`, [uid])).rows[0].code;
  if (gate) throw new AppError(gate, 403, undefined);
  const p = (await q(`select p.country_code, p.legal_first_name || ' ' || p.legal_last_name as legal_name, m.provider_config_id, pc.provider_code
                        from profiles p join lateral market_current(p.country_code) m on true join provider_configs pc on pc.id = m.provider_config_id where p.user_id=$1`, [uid])).rows[0];
  if (!p) throw new AppError('MARKET_PAYOUT_DISABLED', 403, 'Payouts are not currently available for this country.');
  const r = await mustProvider(p.provider_code).registerDestination({ userId: uid, countryCode: p.country_code, type: b.destination_type, accountRef: b.account_ref, legalName: p.legal_name });
  // provider token + masked label only: never raw credentials / PIN
  const ins = await q(
    `insert into payout_destinations (user_id, country_code, provider_code, destination_token, destination_type, masked_label, holder_name_match, verification_state, verified_at)
     values ($1,$2,$3,$4,$5,$6,$7,$8, case when $8='verified' then now() end)
     on conflict (provider_code, destination_token) do nothing returning id, masked_label, verification_state`,
    [uid, p.country_code, p.provider_code, r.token, b.destination_type, r.maskedLabel, r.holderNameMatch, r.verified && r.holderNameMatch !== 'mismatch' ? 'verified' : 'failed']);
  if (!ins.rowCount) throw new AppError('DESTINATION_EXISTS', 409, 'This destination is already registered.');
  res.status(201);
  return ins.rows[0];
}));

// ---------------------------------------------------------------- campaigns (task discovery)
user.get('/campaigns', requireAuth, h(async (req) => {
  const uid = req.auth!.userId;
  const market = String(req.query.market ?? '').toUpperCase();
  const prof = (await q(`select country_code from profiles where user_id=$1`, [uid])).rows[0];
  if (!prof) throw new AppError('PROFILE_INCOMPLETE', 403, 'Please complete your profile first.');
  if (market && market !== prof.country_code) throw new AppError('COUNTRY_MISMATCH', 403, 'This market does not match your profile country.');
  const gate = (await q(`select user_gate_check($1,'tasks') code`, [uid])).rows[0].code as string | null;
  const verificationRequired = gate === 'KYC_REQUIRED';
  if (gate && !verificationRequired) throw new AppError(gate, 403);
  const mc = (await q(
    `select terms.minimum_minor as payout_minimum_minor, terms.currency, terms.membership_name,
            pc.payout_timing_text, pc.payout_fee_flat_minor, pc.payout_fee_bps
       from public.payout_terms_for_user($1) terms
       join profiles p on p.user_id=$1
       join lateral market_current(p.country_code) market on true
       join provider_configs pc on pc.id=market.provider_config_id`,
    [uid],
  )).rows[0];
  const r = await q(
    `select c.id as campaign_id, v.id as version_id, v.version, v.title, v.instructions, v.task_type, v.reward_amount_minor, v.reward_currency,
            v.points_awarded, v.time_limit_minutes, v.terms_version, v.privacy_notice_version,
            coalesce(a.trading_name, a.legal_name) as sponsor
       from campaigns c join campaign_versions v on v.id = c.current_version_id join advertisers a on a.id = c.advertiser_id
      where c.state='active' and a.status='approved' and v.moderation_status='approved' and v.country_code=$1
        and v.valid_from <= now() and (v.valid_to is null or v.valid_to > now())
        and (c.starts_at is null or c.starts_at <= now()) and (c.ends_at is null or c.ends_at > now())
        and campaign_available_minor(c.id, v.reward_currency) >= v.advertiser_charge_minor
        and (select count(*) from campaign_budget_reservations r where r.version_id = v.id and r.state in ('reserved','consumed')) < v.max_outcomes
        and not exists (select 1 from task_assignments t where t.user_id=$2 and t.version_id=v.id and t.status in ('assigned','submitted','settled'))
      order by v.created_at desc limit 50`, [prof.country_code, uid]);
  const liveCampaigns = r.rows.map((x) => ({
    campaign_id: x.campaign_id, terms_version: x.terms_version, privacy_notice_version: x.privacy_notice_version, sponsor: x.sponsor,
    title: x.title,
    instructions: verificationRequired ? 'Complete identity verification to view the full task instructions.' : x.instructions,
    task_type: x.task_type,
    reward: { amount_minor: x.reward_amount_minor, currency: x.reward_currency }, points: x.points_awarded,
    time_limit_minutes: x.time_limit_minutes,
    can_accept: !verificationRequired,
    verification_required: verificationRequired,
    demo_only: false,
    payout_disclosure: mc ? { minimum: { amount_minor: mc.payout_minimum_minor, currency: mc.currency }, rank_name: mc.membership_name, fee_flat_minor: mc.payout_fee_flat_minor, fee_bps: mc.payout_fee_bps, timing: mc.payout_timing_text } : null,
  }));
  const includeLocalDemo = process.env.NODE_ENV === 'development'
    && process.env.LOCAL_DEMO_CAMPAIGNS === 'true'
    && prof.country_code === 'MW';
  const demoCampaigns = includeLocalDemo ? LOCAL_DEMO_CAMPAIGNS.map((x) => ({
    campaign_id: x.campaign_id,
    terms_version: x.terms_version,
    privacy_notice_version: x.privacy_notice_version,
    sponsor: x.sponsor,
    title: x.title,
    instructions: x.instructions,
    task_type: x.task_type,
    reward: { amount_minor: x.reward_amount_minor, currency: x.reward_currency },
    points: x.points_awarded,
    time_limit_minutes: x.time_limit_minutes,
    can_accept: false,
    verification_required: verificationRequired,
    demo_only: true,
    payout_disclosure: mc ? { minimum: { amount_minor: mc.payout_minimum_minor, currency: mc.currency }, rank_name: mc.membership_name, fee_flat_minor: mc.payout_fee_flat_minor, fee_bps: mc.payout_fee_bps, timing: mc.payout_timing_text } : null,
  })) : [];
  // Stable daily shuffle gives each participant a varied feed without reordering it on every refresh.
  const utcDay = new Date().toISOString().slice(0, 10);
  return [...liveCampaigns, ...demoCampaigns].sort((a, b) =>
    sha256(uid + ':' + utcDay + ':' + a.campaign_id).localeCompare(sha256(uid + ':' + utcDay + ':' + b.campaign_id)),
  );
}));

// ---------------------------------------------------------------- tasks
const assignView = (a: any) => ({
  id: a.id, campaign_id: a.campaign_id, status: a.status, assigned_at: a.assigned_at, expires_at: a.expires_at,
  reward: { amount_minor: a.reward_amount_minor, currency: a.reward_currency }, points: a.points_awarded, terms: a.terms_snapshot,
});

user.post('/tasks/:campaignId/assign', requireAuth, idem('task.assign', async (req, res) => {
  z.string().uuid().parse(req.params.campaignId);
  const r = await q(`select * from assign_task($1,$2,$3,$4)`, [req.auth!.userId, req.params.campaignId, req.header('idempotency-key'), req.id]);
  res.status(201);
  return assignView(r.rows[0]);
}));

user.get('/me/tasks', requireAuth, h(async (req) => {
  const r = await q(`select * from task_assignments where user_id=$1 order by assigned_at desc limit 100`, [req.auth!.userId]);
  return r.rows.map(assignView);
}));

user.post('/tasks/:assignmentId/submission', requireAuth, idem('task.submit', async (req, res) => {
  z.string().uuid().parse(req.params.assignmentId);
  const b = z.object({ evidence: z.record(z.any()).refine((e) => JSON.stringify(e).length <= 20_000, 'evidence too large'), client_build: z.string().max(40).optional() }).parse(req.body);
  const hash = sha256(canonicalJson(b.evidence));
  const r = await q(`select * from submit_task($1,$2,$3::jsonb,$4,$5,$6)`, [req.auth!.userId, req.params.assignmentId, JSON.stringify(b.evidence), hash, b.client_build ?? null, req.id]);
  res.status(202);
  const s = r.rows[0];
  return { id: s.id, assignment_id: s.assignment_id, status: s.status, submitted_at: s.submitted_at };
}));

// ---------------------------------------------------------------- rewards (ledger-derived; never mixes currencies)
user.get('/me/rewards', requireAuth, h(async (req) => {
  const uid = req.auth!.userId;
  const bal = await q(
    `select a.currency,
            coalesce(sum(case when a.code='PARTICIPANT_REWARD_PAYABLE' then b.balance_minor end),0)::bigint as available_minor,
            coalesce(sum(case when a.code='PAYOUT_IN_FLIGHT' then b.balance_minor end),0)::bigint as in_flight_minor
       from ledger_accounts a join ledger_balances b on b.account_id = a.id
      where a.owner_type='user' and a.owner_id=$1 and a.code in ('PARTICIPANT_REWARD_PAYABLE','PAYOUT_IN_FLIGHT') group by a.currency`, [uid]);
  const paid = await q(`select currency, coalesce(sum(amount_minor),0)::bigint as paid_minor from payout_requests where user_id=$1 and state='paid' group by currency`, [uid]);
  const mk = (await q(
    `select terms.minimum_minor as payout_minimum_minor, terms.currency, terms.provider_minimum_minor,
            terms.membership_name, terms.membership_price_minor, p.country_code
       from profiles p
       left join lateral public.payout_terms_for_user(p.user_id) terms on true
      where p.user_id=$1`,
    [uid],
  )).rows[0];
  const byCur = new Map<string, any>();
  for (const r of bal.rows) byCur.set(r.currency, { currency: r.currency, available_minor: r.available_minor, in_flight_minor: r.in_flight_minor, paid_minor: 0 });
  for (const r of paid.rows) byCur.set(r.currency, { ...(byCur.get(r.currency) ?? { currency: r.currency, available_minor: 0, in_flight_minor: 0 }), paid_minor: r.paid_minor });
  const primary = mk?.currency ?? 'MWK';
  const p = byCur.get(primary);
  const payoutProgress = mk?.payout_minimum_minor != null
    ? (await q(
        `select
           coalesce(sum(amount_minor) filter (where credited_at >= now() - interval '7 days'), 0)::bigint as last_7_days_minor,
           coalesce(sum(amount_minor) filter (where credited_at >= now() - interval '14 days'), 0)::bigint as last_14_days_minor
           from (
             select currency, amount_minor, awarded_at as credited_at
               from reward_awards where user_id=$1
             union all
             select currency, amount_minor, credited_at
               from referral_commissions where referrer_user_id=$1
           ) earned
          where currency=$2`,
        [uid, primary],
      )).rows[0]
    : null;
  return {
    available: { amount_minor: p?.available_minor ?? 0, currency: primary },
    payout_minimum: mk?.payout_minimum_minor != null ? {
      amount_minor: mk.payout_minimum_minor,
      currency: mk.currency,
      provider_minimum_minor: mk.provider_minimum_minor,
      rank_name: mk.membership_name,
      rank_price_minor: mk.membership_price_minor,
      rank_percent: mk.membership_name ? 75 : null,
    } : null,
    payout_progress: payoutProgress ? {
      currency: primary,
      weekly_target_minor: Math.ceil(Number(mk.payout_minimum_minor) / 2),
      last_7_days_minor: payoutProgress.last_7_days_minor,
      two_week_target_minor: mk.payout_minimum_minor,
      last_14_days_minor: payoutProgress.last_14_days_minor,
      window: 'rolling',
    } : null,
    market: mk?.country_code ?? null, as_of: new Date().toISOString(), balances: [...byCur.values()],
  };
}));

user.get('/me/rewards/ledger', requireAuth, h(async (req) => {
  const uid = req.auth!.userId;
  const lim = pageSize(req.query.limit);
  const cur = decodeCursor(req.query.cursor as string | undefined);
  const r = await q(
    `select l.id, j.posted_at, j.source_type, j.reason_code, l.currency, a.code as account, l.debit_minor, l.credit_minor
       from ledger_lines l join ledger_journals j on j.id = l.journal_id join ledger_accounts a on a.id = l.account_id
      where l.owner_type='user' and l.owner_id=$1 and a.code in ('PARTICIPANT_REWARD_PAYABLE','PAYOUT_IN_FLIGHT')
        ${cur ? `and (j.posted_at, l.id) < ($3::timestamptz, $4::uuid)` : ''}
      order by j.posted_at desc, l.id desc limit $2`, cur ? [uid, lim + 1, cur.t, cur.id] : [uid, lim + 1]);
  const rows = r.rows.slice(0, lim);
  return {
    entries: rows.map((x) => ({ id: x.id, at: x.posted_at, type: x.source_type, reason: x.reason_code, account: x.account, currency: x.currency, debit_minor: x.debit_minor, credit_minor: x.credit_minor })),
    next_cursor: r.rows.length > lim ? encodeCursor({ t: rows[rows.length - 1].posted_at, id: rows[rows.length - 1].id }) : null,
  };
}));

// ---------------------------------------------------------------- payouts
const quoteView = (p: any) => ({
  id: p.id, gross: { amount_minor: p.amount_minor, currency: p.currency }, fee: { amount_minor: p.fee_minor, currency: p.currency },
  net: { amount_minor: p.net_amount_minor, currency: p.currency }, destination_id: p.destination_id, provider: p.provider_code,
  expected_timing: p.timing_text, disclosure_version: p.disclosure_version, expires_at: p.expires_at,
});
const payoutView = (p: any) => ({
  id: p.id, state: p.state, gross: { amount_minor: p.amount_minor, currency: p.currency }, fee: { amount_minor: p.fee_minor, currency: p.currency },
  net: { amount_minor: p.net_amount_minor, currency: p.currency }, requested_at: p.requested_at, paid_at: p.paid_at, failure: p.failure_code_safe,
  reference: p.id, provider_reference: p.provider_txn_ref ?? null,
});

user.post('/payouts/quote', requireAuth, idem('payout.quote', async (req, res) => {
  const b = z.object({ destination_id: z.string().uuid(), amount_minor: z.number().int().positive() }).parse(req.body);
  const r = await q(`select * from create_payout_quote($1,$2,$3,$4,$5)`, [req.auth!.userId, b.destination_id, b.amount_minor, req.header('idempotency-key'), req.id]);
  res.status(201);
  return quoteView(r.rows[0]);
}));

user.post('/payouts', requireAuth, idem('payout.request', async (req, res) => {
  const b = z.object({ quote_id: z.string().uuid() }).parse(req.body);
  const r = await q(`select * from request_payout($1,$2,$3,$4)`, [req.auth!.userId, b.quote_id, req.header('idempotency-key'), req.id]);
  res.status(201);
  return payoutView(r.rows[0]);
}));

user.get('/payouts/:id', requireAuth, h(async (req) => {
  z.string().uuid().parse(req.params.id);
  const r = await q(`select * from payout_requests where id=$1 and user_id=$2`, [req.params.id, req.auth!.userId]);
  if (!r.rowCount) throw new AppError('NOT_FOUND', 404, 'Not found.');
  const hist = await q(`select to_state as state, created_at from payout_state_history where payout_id=$1 order by created_at`, [req.params.id]);
  return { ...payoutView(r.rows[0]), history: hist.rows };
}));

user.get('/me/payouts', requireAuth, h(async (req) => {
  const r = await q(`select * from payout_requests where user_id=$1 order by requested_at desc limit 100`, [req.auth!.userId]);
  return r.rows.map(payoutView);
}));

user.post('/payouts/:id/cancel', requireAuth, h(async (req) => {
  z.string().uuid().parse(req.params.id);
  const own = await q(`select 1 from payout_requests where id=$1 and user_id=$2`, [req.params.id, req.auth!.userId]);
  if (!own.rowCount) throw new AppError('NOT_FOUND', 404, 'Not found.');
  const r = await q(`select * from payout_cancel($1,'user',$2,'user_cancelled',$3)`, [req.params.id, req.auth!.userId, req.id]);
  return payoutView(r.rows[0]);
}));

// ---------------------------------------------------------------- memberships (task caps stay separate from reward accounting)
user.get('/memberships', h(async (req) => {
  const country = String(req.query.market ?? '').toUpperCase();
  const r = await q(
    `select id, code, display_name, feature_entitlements, price_minor, currency, billing_period, term_days, renewal_rule, cancellation_rule, refund_rule, country_code
       from membership_products where published_at is not null and active_from <= now() and (active_to is null or active_to > now())
        ${country ? 'and country_code = $1' : ''} order by price_minor`, country ? [country] : []);
  return r.rows;
}));

user.get('/me/memberships', requireAuth, h(async (req) => {
  const r = await q(`select m.id, m.product_id, m.state, m.approval_state, m.starts_at, m.ends_at, m.auto_renew, p.display_name, p.code,
                           p.feature_entitlements, p.price_minor, p.currency,
                           latest_payment.state as latest_payment_state, latest_payment.paid_at as latest_payment_at,
                           pending.id as pending_upgrade_id, pending.to_product_id as pending_upgrade_product_id,
                           pending.target_name as pending_upgrade_name, pending.amount_minor as pending_upgrade_amount_minor,
                           pending.currency as pending_upgrade_currency, pending.state as pending_upgrade_state,
                           pending.payment_state as pending_upgrade_payment_state
                      from memberships m join membership_products p on p.id=m.product_id
                      left join lateral (
                        select pay.state, pay.paid_at from membership_payments pay where pay.membership_id=m.id
                         order by pay.created_at desc limit 1
                      ) latest_payment on true
                      left join lateral (
                        select u.id, u.to_product_id, target.display_name as target_name, u.amount_minor, u.currency,
                               u.state, pay.state as payment_state
                          from membership_upgrades u join membership_payments pay on pay.id=u.payment_id
                          join membership_products target on target.id=u.to_product_id
                         where u.membership_id=m.id and u.state in ('pending','pending_approval')
                           and pay.state in ('pending','settled')
                         order by u.created_at desc limit 1
                      ) pending on true
                     where m.user_id=$1 order by m.created_at desc`, [req.auth!.userId]);
  return r.rows;
}));

user.post('/memberships/checkout', requireAuth, idem('membership.checkout', async (req, res) => {
  const b = z.object({ product_id: z.string().uuid() }).parse(req.body);
  const uid = req.auth!.userId;
  const checkoutKey = uid + ':membership_purchase:' + req.header('idempotency-key');
  const pay = (await q(`select * from create_membership_checkout($1,$2,'mock',$3)`, [uid, b.product_id, checkoutKey])).rows[0];
  const s = await mustProvider(pay.provider_code).createMembershipCheckout({ paymentId: pay.id, amountMinor: pay.amount_minor, currency: pay.currency, userId: uid });
  res.status(201);
  // A settled payment enters the admin approval queue; entitlements remain inactive until approval.
  return { payment_id: pay.id, membership_id: pay.membership_id, provider_code: pay.provider_code, amount: { amount_minor: pay.amount_minor, currency: pay.currency }, checkout_url: s.checkoutUrl };
}));

user.post('/memberships/upgrade-checkout', requireAuth, idem('membership.upgrade', async (req, res) => {
  const b = z.object({ membership_id: z.string().uuid(), product_id: z.string().uuid() }).parse(req.body);
  const uid = req.auth!.userId;
  const checkoutKey = uid + ':membership_upgrade:' + req.header('idempotency-key');
  const pay = (await q(`select * from create_membership_upgrade_checkout($1,$2,$3,'mock',$4)`,
    [uid, b.membership_id, b.product_id, checkoutKey])).rows[0];
  const session = await mustProvider(pay.provider_code).createMembershipCheckout({
    paymentId: pay.id, amountMinor: pay.amount_minor, currency: pay.currency, userId: uid,
  });
  res.status(201);
  return {
    payment_id: pay.id, membership_id: pay.membership_id, provider_code: pay.provider_code,
    amount: { amount_minor: pay.amount_minor, currency: pay.currency }, checkout_url: session.checkoutUrl,
    note: 'After provider settlement, an admin must approve the upgrade. The current membership end date is retained.',
  };
}));
user.post('/memberships/:id/cancel', requireAuth, h(async (req) => {
  z.string().uuid().parse(req.params.id);
  const r = await q(`select * from cancel_membership($1,$2,$3)`, [req.auth!.userId, req.params.id, 'user_cancelled']);
  return { id: r.rows[0].id, state: r.rows[0].state, auto_renew: r.rows[0].auto_renew, ends_at: r.rows[0].ends_at, note: r.rows[0].state === 'cancelled' ? 'Pending checkout cancelled; no task cap was activated.' : 'Your task cap remains active until the paid term ends. Verified rewards and payout rights are unchanged.' };
}));

// ---------------------------------------------------------------- notifications, support, data requests (FR-14)
const NOTIFICATION_COPY: Record<string, { title: string; body: string; destination: string }> = {
  task_rejected: { title: 'Task decision', body: 'This task was not approved. You can contact support if you need help understanding the decision.', destination: 'support' },
  reward_posted: { title: 'Reward added', body: 'Your verified task reward has been added to your rewards balance.', destination: 'rewards' },
  payout_paid: { title: 'Payout confirmed', body: 'Your payout was confirmed by the payment provider.', destination: 'rewards' },
  payout_failed: { title: 'Payout needs attention', body: 'Your payout could not be completed. Review your rewards page or contact support.', destination: 'rewards' },
  payout_returned: { title: 'Payout returned', body: 'The payment provider returned your payout. The balance is available again.', destination: 'rewards' },
  payout_cancelled: { title: 'Payout cancelled', body: 'Your payout request was cancelled.', destination: 'rewards' },
  membership_approval_pending: { title: 'Payment confirmed', body: 'Your selected rank is waiting for admin approval. It becomes active after review.', destination: 'membership' },
  membership_upgrade_approval_pending: { title: 'Upgrade payment confirmed', body: 'Your selected higher rank is waiting for admin approval. Your current task allowance remains active during review.', destination: 'membership' },
  membership_activated: { title: 'Rank approved', body: 'Your selected rank is now active and its task allowance is available.', destination: 'membership' },
  membership_upgrade_settled: { title: 'Rank approved', body: 'Your higher task allowance is now active for the remainder of your current membership term.', destination: 'membership' },
  identity_approved: { title: 'Identity details approved', body: 'The details you submitted passed account review. Access still depends on your country and account eligibility.', destination: 'account' },
  identity_rejected: { title: 'Identity review update', body: 'We could not approve the details you submitted. Check your account for the next step or contact support.', destination: 'account' },
  identity_more_information: { title: 'More identity details needed', body: 'A reviewer needs an update to your submitted details. Open the account verification form to continue.', destination: 'account' },
  identity_expired: { title: 'Identity review expired', body: 'Open the account verification form to submit updated details.', destination: 'account' },
  identity_restricted: { title: 'Identity check update', body: 'Your case needs specialist review. Contact support if you need an update.', destination: 'support' },
  identity_in_review: { title: 'Identity check in review', body: 'Your identity case needs additional review. We will update you when it is complete.', destination: 'account' },
  support_reply: { title: 'Support replied', body: 'There is a new reply to your support request.', destination: 'support' },
};

user.get('/me/notifications', requireAuth, h(async (req) => {
  const uid = req.auth!.userId;
  const [rows, count] = await Promise.all([
    q(`select id, template_code, related_resource_type, related_resource_id, state, queued_at
          from notifications where user_id=$1 order by queued_at desc limit 100`, [uid]),
    q(`select count(*)::int as unread_count from notifications where user_id=$1 and state <> 'read'`, [uid]),
  ]);
  const items = rows.rows.map((row) => ({
    ...row,
    ...(NOTIFICATION_COPY[row.template_code] ?? { title: 'Zola update', body: 'You have a new update in your account.', destination: 'inbox' }),
  }));
  return { items, unread_count: count.rows[0]?.unread_count ?? 0 };
}));

user.post('/me/notifications/read-all', requireAuth, h(async (req) => {
  const result = await q(`update notifications set state='read' where user_id=$1 and state <> 'read'`, [req.auth!.userId]);
  return { marked_read: result.rowCount ?? 0 };
}));

user.post('/me/notifications/:id/read', requireAuth, h(async (req) => {
  const id = z.string().uuid().parse(req.params.id);
  const uid = req.auth!.userId;
  const result = await q(`update notifications set state='read' where id=$1 and user_id=$2 returning id`, [id, uid]);
  if (!result.rowCount) {
    const existing = await q(`select id from notifications where id=$1 and user_id=$2`, [id, uid]);
    if (!existing.rowCount) throw new AppError('NOT_FOUND', 404, 'Notification not found.');
  }
  return { id, state: 'read' };
}));

const supportBody = z.string().trim().min(1).max(4000);

user.post('/support/cases', requireAuth, h(async (req, res) => {
  const b = z.object({
    category: z.enum(['payout', 'task', 'kyc', 'membership', 'complaint', 'appeal', 'other']),
    subject: z.string().trim().min(3).max(160),
    message: supportBody,
  }).parse(req.body);
  const result = await tx(async (c) => {
    const ticket = (await c.query(
      `insert into support_cases (user_id, category, subject, due_at)
       values ($1,$2,$3,now() + interval '3 days') returning id, state, due_at, opened_at`,
      [req.auth!.userId, b.category, b.subject],
    )).rows[0];
    await c.query(
      `insert into support_messages (case_id, sender_type, sender_id, visibility, body)
       values ($1,'user',$2,'public',$3)`,
      [ticket.id, req.auth!.userId, b.message],
    );
    return ticket;
  });
  res.status(201);
  return result;
}));

user.get('/me/support', requireAuth, h(async (req) => (await q(
  `select c.id, c.category, c.priority, c.state, c.subject, c.opened_at, c.due_at, c.resolved_at,
          last_message.body as last_message, last_message.created_at as last_message_at
     from support_cases c
     left join lateral (
       select body, created_at from support_messages
        where case_id=c.id and visibility='public' order by created_at desc limit 1
     ) last_message on true
    where c.user_id=$1 order by c.opened_at desc limit 50`, [req.auth!.userId])).rows));

user.get('/me/support/:id', requireAuth, h(async (req) => {
  const id = z.string().uuid().parse(req.params.id);
  const uid = req.auth!.userId;
  const ticket = (await q(
    `select id, category, priority, state, subject, opened_at, due_at, resolved_at
       from support_cases where id=$1 and user_id=$2`, [id, uid])).rows[0];
  if (!ticket) throw new AppError('NOT_FOUND', 404, 'Support request not found.');
  const messages = (await q(
    `select id, sender_type, body, created_at from support_messages
       where case_id=$1 and visibility='public' order by created_at asc, id asc`, [id])).rows;
  return { case: ticket, messages };
}));

user.post('/me/support/:id/messages', requireAuth, h(async (req) => {
  const id = z.string().uuid().parse(req.params.id);
  const body = z.object({ message: supportBody }).parse(req.body).message;
  const uid = req.auth!.userId;
  return tx(async (c) => {
    const ticket = (await c.query(
      `select id, state from support_cases where id=$1 and user_id=$2 for update`, [id, uid])).rows[0];
    if (!ticket) throw new AppError('NOT_FOUND', 404, 'Support request not found.');
    if (ticket.state === 'closed') throw new AppError('INVALID_STATE', 409, 'This request is closed. Open a new request if you still need help.');
    const result = (await c.query(
      `insert into support_messages (case_id, sender_type, sender_id, visibility, body)
       values ($1,'user',$2,'public',$3) returning id, created_at`, [id, uid, body])).rows[0];
    if (ticket.state === 'resolved' || ticket.state === 'waiting_user') {
      await c.query(`update support_cases set state='open', resolved_at=null where id=$1`, [id]);
    }
    return result;
  });
}));

user.post('/me/data-requests', requireAuth, h(async (req, res) => {
  const b = z.object({ type: z.enum(['export', 'correction', 'deletion']), detail: z.string().max(500).optional() }).parse(req.body);
  const r = await q(`insert into support_cases (user_id, category, subject, priority, due_at, privacy_class) values ($1,'data_request',$2,'high', now() + interval '30 days','restricted') returning id, due_at`,
    [req.auth!.userId, `data_request:${b.type}`]);
  res.status(201);
  return { id: r.rows[0].id, due_at: r.rows[0].due_at,
    note: b.type === 'deletion' ? 'Account data will be removed where permitted. Records we are legally required to keep (e.g. financial and AML records) are retained for the required period.' : 'We will respond within the policy period.' };
}));

user.get('/me/data-export', requireAuth, h(async (req) => {
  const uid = req.auth!.userId;
  const one = async (sql: string) => (await q(sql, [uid])).rows;
  return {
    generated_at: new Date().toISOString(),
    profile: (await one(`select country_code, legal_first_name, legal_last_name, display_name, date_of_birth, phone_e164, locale, timezone, account_state, created_at from profiles where user_id=$1`))[0] ?? null,
    consents: await one(`select document_type, version, accepted_at, withdrawn_at from user_consents where user_id=$1`),
    tasks: await one(`select id, campaign_id, status, assigned_at, reward_amount_minor, reward_currency from task_assignments where user_id=$1`),
    rewards: await one(`select id, amount_minor, currency, awarded_at from reward_awards where user_id=$1`),
    payouts: await one(`select id, state, amount_minor, fee_minor, currency, requested_at from payout_requests where user_id=$1`),
    memberships: await one(`select id, state, starts_at, ends_at from memberships where user_id=$1`),
  };
}));



