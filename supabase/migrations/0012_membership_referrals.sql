begin;

-- One-level referral reward: 25% of a referred member's first settled membership payment.
-- Production stays inactive until market counsel/compliance evidence is recorded.
create table public.referral_programs (
  id                 uuid primary key default gen_random_uuid(),
  country_code       char(2) not null references public.countries(code),
  currency           char(3) not null references public.currencies(code),
  version            int not null check (version > 0),
  state              text not null default 'draft' check (state in ('draft','review','active','suspended','retired')),
  commission_bps     smallint not null default 2500 check (commission_bps = 2500),
  reward_basis       text not null default 'first_settled_membership_payment'
                       check (reward_basis = 'first_settled_membership_payment'),
  legal_review_ref   text,
  approval_ticket    text,
  reviewed_at        timestamptz,
  approved_by        uuid,
  proposed_by        uuid,
  effective_from     timestamptz not null default now(),
  effective_to       timestamptz,
  created_at         timestamptz not null default now(),
  unique (country_code, currency, version),
  check (effective_to is null or effective_to > effective_from),
  check (approved_by is null or approved_by <> proposed_by),
  constraint referral_activation_needs_evidence check (
    state <> 'active' or (legal_review_ref is not null and approval_ticket is not null
      and reviewed_at is not null and approved_by is not null and proposed_by is not null)
  )
);
create unique index referral_program_one_active_uq
  on public.referral_programs (country_code, currency)
  where state = 'active' and effective_to is null;

create or replace function public.referral_program_guard() returns trigger
language plpgsql as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'IMMUTABLE_RECORD: referral program versions are retained' using errcode = 'P0001';
  end if;
  if old.state = 'active' and
     (new.country_code, new.currency, new.version, new.commission_bps, new.reward_basis,
      new.legal_review_ref, new.approval_ticket, new.reviewed_at, new.approved_by, new.proposed_by,
      new.effective_from) is distinct from
     (old.country_code, old.currency, old.version, old.commission_bps, old.reward_basis,
      old.legal_review_ref, old.approval_ticket, old.reviewed_at, old.approved_by, old.proposed_by,
      old.effective_from) then
    raise exception 'IMMUTABLE_RECORD: active referral terms require a new version' using errcode = 'P0001';
  end if;
  if old.state = 'active' and new.state not in ('active','suspended','retired') then
    raise exception 'INVALID_REFERRAL_PROGRAM_TRANSITION' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger referral_program_guard before update or delete on public.referral_programs
  for each row execute function public.referral_program_guard();

create table public.referral_codes (
  id              uuid primary key default gen_random_uuid(),
  owner_user_id   uuid not null unique references public.profiles(user_id) on delete restrict,
  code            char(16) not null unique check (code ~ '^[A-F0-9]{16}$'),
  active          boolean not null default true,
  created_at      timestamptz not null default now(),
  revoked_at      timestamptz,
  check (active = (revoked_at is null))
);

create table public.referral_attributions (
  referred_user_id uuid primary key references public.profiles(user_id) on delete restrict,
  referrer_user_id uuid not null references public.profiles(user_id) on delete restrict,
  referral_code_id uuid not null references public.referral_codes(id) on delete restrict,
  country_code     char(2) not null references public.countries(code),
  source           text not null default 'onboarding' check (source = 'onboarding'),
  attributed_at    timestamptz not null default now(),
  unique (referred_user_id, referrer_user_id),
  check (referred_user_id <> referrer_user_id)
);
create index referral_attributions_referrer_idx on public.referral_attributions (referrer_user_id, attributed_at desc);

create or replace function public.referral_attribution_guard() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_owner uuid; v_referrer_country char(2); v_referred_country char(2);
begin
  if tg_op <> 'INSERT' then
    raise exception 'IMMUTABLE_RECORD: referral attribution cannot be changed or deleted' using errcode = 'P0001';
  end if;
  select owner_user_id into v_owner from public.referral_codes where id = new.referral_code_id and active;
  if v_owner is distinct from new.referrer_user_id then raise exception 'INVALID_REFERRAL_CODE'; end if;
  select country_code into v_referrer_country from public.profiles where user_id = new.referrer_user_id;
  select country_code into v_referred_country from public.profiles where user_id = new.referred_user_id;
  if v_referrer_country is distinct from new.country_code or v_referred_country is distinct from new.country_code then
    raise exception 'REFERRAL_MARKET_MISMATCH';
  end if;
  return new;
end $$;
create trigger referral_attribution_guard before insert or update or delete on public.referral_attributions
  for each row execute function public.referral_attribution_guard();

create table public.referral_commissions (
  id                       uuid primary key default gen_random_uuid(),
  referrer_user_id         uuid not null references public.profiles(user_id) on delete restrict,
  referred_user_id         uuid not null unique references public.profiles(user_id) on delete restrict,
  membership_payment_id    uuid not null unique references public.membership_payments(id) on delete restrict,
  program_id               uuid not null references public.referral_programs(id) on delete restrict,
  currency                 char(3) not null references public.currencies(code),
  basis_amount_minor       bigint not null check (basis_amount_minor > 0),
  commission_bps           smallint not null check (commission_bps = 2500),
  amount_minor             bigint not null check (amount_minor > 0),
  ledger_journal_id        uuid not null unique references public.ledger_journals(id),
  credited_at              timestamptz not null default now(),
  created_at               timestamptz not null default now(),
  foreign key (referred_user_id, referrer_user_id)
    references public.referral_attributions(referred_user_id, referrer_user_id),
  check (amount_minor = floor(basis_amount_minor::numeric * commission_bps / 10000)::bigint)
);
create index referral_commissions_referrer_idx on public.referral_commissions (referrer_user_id, credited_at desc);

create or replace function public.referral_commission_guard() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_pay record; v_journal record; v_program record;
begin
  if tg_op <> 'INSERT' then
    raise exception 'IMMUTABLE_RECORD: referral commission records cannot be changed or deleted' using errcode = 'P0001';
  end if;
  select pay.state, pay.amount_minor, pay.currency, m.user_id
    into v_pay
    from public.membership_payments pay join public.memberships m on m.id = pay.membership_id
   where pay.id = new.membership_payment_id;
  if not found or v_pay.state <> 'settled' or v_pay.user_id <> new.referred_user_id
     or v_pay.amount_minor <> new.basis_amount_minor or v_pay.currency <> new.currency then
    raise exception 'REFERRAL_REQUIRES_SETTLED_MEMBERSHIP_PAYMENT';
  end if;
  select country_code, currency, commission_bps, state, effective_from, effective_to into v_program
    from public.referral_programs where id = new.program_id;
  if not found or v_program.state <> 'active' or v_program.currency <> new.currency
     or v_program.commission_bps <> new.commission_bps or new.credited_at < v_program.effective_from
     or (v_program.effective_to is not null and new.credited_at >= v_program.effective_to)
     or not exists (select 1 from public.referral_attributions ra where ra.referred_user_id=new.referred_user_id
                     and ra.referrer_user_id=new.referrer_user_id and ra.country_code=v_program.country_code) then
    raise exception 'REFERRAL_PROGRAM_NOT_ACTIVE';
  end if;
  select source_type, source_id, event_key, currency into v_journal
    from public.ledger_journals where id = new.ledger_journal_id;
  if not found or v_journal.source_type <> 'referral_commission'
     or v_journal.source_id <> new.membership_payment_id::text
     or v_journal.event_key <> 'referral_commission:' || new.membership_payment_id::text
     or v_journal.currency <> new.currency then
    raise exception 'REFERRAL_LEDGER_JOURNAL_MISMATCH';
  end if;
  return new;
end $$;
create trigger referral_commission_guard before insert or update or delete on public.referral_commissions
  for each row execute function public.referral_commission_guard();

-- Extend the typed ledger map so referral commissions are an explicit acquisition expense.
create or replace function public.ledger_code_type(p_code text) returns text
language sql immutable as $$
  select case p_code
    when 'CASH_CLEARING' then 'asset'
    when 'CAMPAIGN_FUNDS' then 'liability'
    when 'PARTICIPANT_REWARD_PAYABLE' then 'liability'
    when 'PAYOUT_IN_FLIGHT' then 'liability'
    when 'MEMBERSHIP_DEFERRED_REVENUE' then 'liability'
    when 'TAX_PAYABLE' then 'liability'
    when 'SUSPENSE' then 'liability'
    when 'PLATFORM_FEE_REVENUE' then 'revenue'
    when 'MEMBERSHIP_REVENUE' then 'revenue'
    when 'PROVIDER_FEE_EXPENSE' then 'expense'
    when 'ADJUSTMENT_EXPENSE' then 'expense'
    when 'REFERRAL_MARKETING_EXPENSE' then 'expense'
    else null end $$;

create or replace function public.award_first_referral_membership_payment() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_referred uuid; v_country char(2); v_referrer uuid; v_program public.referral_programs;
  v_expense uuid; v_payable uuid; v_journal uuid; v_amount bigint;
begin
  if old.state = 'settled' or new.state <> 'settled' then return new; end if;

  select m.user_id, p.country_code into v_referred, v_country
    from public.memberships m join public.profiles p on p.user_id = m.user_id
   where m.id = new.membership_id;
  if not found then return new; end if;

  -- Serialise this user's settlement events so only the earliest settled purchase can earn a reward.
  perform 1 from public.profiles where user_id = v_referred for update;
  if exists (
    select 1 from public.membership_payments prior
      join public.memberships prior_membership on prior_membership.id = prior.membership_id
     where prior_membership.user_id = v_referred and prior.id <> new.id and prior.paid_at is not null
  ) then return new; end if;

  select ra.referrer_user_id into v_referrer
    from public.referral_attributions ra
   where ra.referred_user_id = v_referred and ra.country_code = v_country;
  if not found or v_referrer = v_referred then return new; end if;

  select * into v_program from public.referral_programs rp
   where rp.country_code = v_country and rp.currency = new.currency and rp.state = 'active'
     and rp.effective_from <= now() and (rp.effective_to is null or rp.effective_to > now())
   order by rp.version desc limit 1;
  if not found then return new; end if;

  v_amount := floor(new.amount_minor::numeric * v_program.commission_bps / 10000)::bigint;
  if v_amount <= 0 then return new; end if;

  v_expense := public.ledger_account('REFERRAL_MARKETING_EXPENSE', new.currency);
  v_payable := public.ledger_account('PARTICIPANT_REWARD_PAYABLE', new.currency, 'user', v_referrer);
  v_journal := public.post_journal(
    'referral_commission', new.id::text, 'referral_commission:' || new.id::text, new.currency,
    jsonb_build_array(
      jsonb_build_object('account_id', v_expense, 'debit', v_amount, 'credit', 0),
      jsonb_build_object('account_id', v_payable, 'debit', 0, 'credit', v_amount)
    ),
    'system', null, 'REFERRAL_FIRST_SETTLED_MEMBERSHIP_PAYMENT', null
  );

  insert into public.referral_commissions
    (referrer_user_id, referred_user_id, membership_payment_id, program_id, currency,
     basis_amount_minor, commission_bps, amount_minor, ledger_journal_id)
  values
    (v_referrer, v_referred, new.id, v_program.id, new.currency,
     new.amount_minor, v_program.commission_bps, v_amount, v_journal);
  return new;
end $$;
create trigger membership_payment_referral_award
  after update of state on public.membership_payments
  for each row execute function public.award_first_referral_membership_payment();

-- Participants can read only their own code, referrals, and resulting commissions.
alter table public.referral_programs enable row level security;
alter table public.referral_codes enable row level security;
alter table public.referral_attributions enable row level security;
alter table public.referral_commissions enable row level security;
revoke all on public.referral_programs, public.referral_codes, public.referral_attributions, public.referral_commissions from anon, authenticated;
create policy referral_codes_read_own on public.referral_codes for select to authenticated using (owner_user_id = auth.uid());
grant select (id, owner_user_id, code, active, created_at) on public.referral_codes to authenticated;


grant select, insert, update, delete on public.referral_programs, public.referral_codes, public.referral_attributions, public.referral_commissions to service_role;
revoke insert, update, delete, truncate on public.referral_programs, public.referral_codes, public.referral_attributions, public.referral_commissions from service_role;
grant insert on public.referral_codes, public.referral_attributions to service_role;

commit;