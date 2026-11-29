-- =====================================================================
-- Zola — International Rewards Platform
-- 0001_schema.sql : tables, constraints, immutability triggers
-- Blueprint refs: section 10 (data model), 5.3 (ledger invariants)
-- Money: integer minor units + ISO 4217 code. Never floats.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------- helpers ----------
create or replace function public.set_updated_at() returns trigger
language plpgsql as $$
begin new.updated_at := now(); return new; end $$;

create or replace function public.reject_mutation() returns trigger
language plpgsql as $$
begin
  raise exception 'IMMUTABLE_RECORD: % on %.% is not permitted; post a linked reversal/adjustment instead',
    tg_op, tg_table_schema, tg_table_name using errcode = 'P0001';
end $$;

-- ---------- reference data ----------
create table public.currencies (
  code           char(3) primary key check (code ~ '^[A-Z]{3}$'),
  minor_exponent smallint not null check (minor_exponent between 0 and 4),
  name           text not null
);

create table public.legal_entities (
  id           uuid primary key default gen_random_uuid(),
  code         text not null unique,
  name         text not null,
  country_code char(2) not null,
  created_at   timestamptz not null default now()
);

-- Canonical country directory. Visibility is independent of market approval (FR-01).
create table public.countries (
  code                  char(2) primary key check (code ~ '^[A-Z]{2}$'),
  name                  text not null,
  region                text,
  calling_code          text,
  default_locale        text not null default 'en',
  active_in_directory   boolean not null default true,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  updated_by            uuid
);
create index countries_name_idx on public.countries (lower(name));
create trigger countries_updated before update on public.countries
  for each row execute function public.set_updated_at();

-- Provider routes (non-secret config only). Secrets live in the backend secret manager.
create table public.provider_configs (
  id                       uuid primary key default gen_random_uuid(),
  provider_code            text not null,
  country_code             char(2) not null references public.countries(code),
  currency                 char(3) not null references public.currencies(code),
  status                   text not null default 'active' check (status in ('active','suspended','retired')),
  payout_min_minor         bigint not null check (payout_min_minor >= 0),
  payout_fee_flat_minor    bigint not null default 0 check (payout_fee_flat_minor >= 0),
  payout_fee_bps           int    not null default 0 check (payout_fee_bps between 0 and 10000),
  payout_timing_text       text   not null,
  disclosure_version       text   not null default 'v1',
  settle_on_webhook        boolean not null default false,
  evidence_ref             text,
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now(),
  unique (provider_code, country_code, currency)
);
create trigger provider_configs_updated before update on public.provider_configs
  for each row execute function public.set_updated_at();

-- Versioned market capabilities (blueprint 6.1, 10.1). A general "enabled" flag is NOT enough.
create table public.country_market_controls (
  country_code                char(2) not null references public.countries(code),
  version                     int  not null check (version >= 1),
  state                       text not null check (state in ('not_ready','review','approved','suspended','retired')),
  registration_enabled        boolean not null default false,
  tasks_enabled               boolean not null default false,
  reward_posting_enabled      boolean not null default false,
  membership_enabled          boolean not null default false,
  advertiser_funding_enabled  boolean not null default false,
  payout_enabled              boolean not null default false,
  fx_enabled                  boolean not null default false,
  payout_currency             char(3) references public.currencies(code),
  provider_config_id          uuid references public.provider_configs(id),
  effective_from              timestamptz not null default now(),
  effective_to                timestamptz,
  legal_review_ref            text,
  approval_ticket             text,
  reviewed_at                 timestamptz,
  approved_by                 uuid,
  proposed_by                 uuid,
  updated_by                  uuid,
  created_at                  timestamptz not null default now(),
  primary key (country_code, version),
  -- no capability may be true unless state=approved
  constraint market_caps_need_approved check (
    state = 'approved' or not (registration_enabled or tasks_enabled or reward_posting_enabled
      or membership_enabled or advertiser_funding_enabled or payout_enabled or fx_enabled)),
  -- ... and required evidence exists
  constraint market_caps_need_evidence check (
    not (registration_enabled or tasks_enabled or reward_posting_enabled or membership_enabled
      or advertiser_funding_enabled or payout_enabled or fx_enabled)
    or (legal_review_ref is not null and approval_ticket is not null
        and approved_by is not null and reviewed_at is not null)),
  constraint market_money_needs_currency check (
    not (tasks_enabled or reward_posting_enabled or payout_enabled) or payout_currency is not null),
  constraint market_payout_needs_provider check (
    not payout_enabled or provider_config_id is not null),
  constraint market_dual_control check (approved_by is null or proposed_by is null or approved_by <> proposed_by)
);
-- One current (open-ended) version per country.
create unique index market_one_current on public.country_market_controls (country_code) where effective_to is null;

-- Versions are immutable after activation; only effective_to may be closed once.
create or replace function public.market_controls_guard() returns trigger
language plpgsql as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'IMMUTABLE_RECORD: market versions cannot be deleted' using errcode = 'P0001';
  end if;
  if (to_jsonb(new) - 'effective_to') is distinct from (to_jsonb(old) - 'effective_to')
     or old.effective_to is not null then
    raise exception 'IMMUTABLE_RECORD: market version % v% is immutable', old.country_code, old.version
      using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger market_controls_guard before update or delete on public.country_market_controls
  for each row execute function public.market_controls_guard();

-- Dual-control change requests (proposer cannot approve)
create table public.market_change_requests (
  id           uuid primary key default gen_random_uuid(),
  country_code char(2) not null references public.countries(code),
  changes      jsonb not null,
  reason       text not null,
  status       text not null default 'proposed' check (status in ('proposed','approved','rejected','withdrawn')),
  proposed_by  uuid not null,
  approved_by  uuid,
  decided_at   timestamptz,
  resulting_version int,
  created_at   timestamptz not null default now(),
  check (approved_by is null or approved_by <> proposed_by)
);

-- ---------- identity ----------
create table public.profiles (
  user_id          uuid primary key references auth.users(id) on delete restrict,
  country_code     char(2) references public.countries(code),
  legal_first_name text,
  legal_last_name  text,
  display_name     text,
  date_of_birth    date,
  phone_e164       text check (phone_e164 is null or phone_e164 ~ '^\+[1-9][0-9]{6,14}$'),
  locale           text not null default 'en',
  timezone         text not null default 'UTC',
  account_state    text not null default 'active' check (account_state in ('active','restricted','suspended','closed')),
  email_verified_at timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create unique index profiles_phone_uq on public.profiles (phone_e164) where phone_e164 is not null;
create index profiles_country_state_idx on public.profiles (country_code, account_state);
create trigger profiles_updated before update on public.profiles
  for each row execute function public.set_updated_at();

create table public.user_consents (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users(id),
  document_type text not null,
  version       text not null,
  locale        text not null default 'en',
  accepted_at   timestamptz not null default now(),
  source        text not null default 'api',
  ip_hash       text,
  device_ref    text,
  withdrawn_at  timestamptz,
  supersedes_id uuid references public.user_consents(id),
  created_at    timestamptz not null default now(),
  unique (user_id, document_type, version, accepted_at)
);
create index user_consents_user_idx on public.user_consents (user_id, accepted_at);

create table public.user_roles (
  id           uuid primary key default gen_random_uuid(),
  auth_user_id uuid not null references auth.users(id),
  role_code    text not null check (role_code in ('support_agent','kyc_analyst','campaign_reviewer',
                  'finance_operator','compliance_officer','market_approver','super_admin','auditor')),
  scope_type   text not null default 'global',
  scope_id     text not null default '',
  granted_by   uuid not null,
  granted_at   timestamptz not null default now(),
  expires_at   timestamptz,
  revoked_at   timestamptz,
  grant_reason text not null,
  check (granted_by <> auth_user_id)           -- grant requires a distinct actor
);
create unique index user_roles_active_uq on public.user_roles (auth_user_id, role_code, scope_type, scope_id)
  where revoked_at is null;

create table public.kyc_cases (
  id                  uuid primary key default gen_random_uuid(),
  user_id             uuid not null references auth.users(id),
  country_code        char(2) not null references public.countries(code),
  provider_code       text not null,
  provider_case_ref   text not null,
  status              text not null default 'pending' check (status in
                        ('not_started','pending','more_information','approved','rejected','expired','restricted','escalated')),
  risk_tier           text not null default 'standard' check (risk_tier in ('low','standard','high')),
  document_type       text,
  name_match          text,
  liveness_result     text,
  screening_state     text,
  opened_at           timestamptz not null default now(),
  decided_at          timestamptz,
  decision_code       text,
  decision_reason_safe text,
  reviewer_id         uuid,
  second_reviewer_id  uuid,
  next_review_at      timestamptz,
  expires_at          timestamptz,
  created_at          timestamptz not null default now(),
  unique (provider_code, provider_case_ref),
  check (second_reviewer_id is null or second_reviewer_id <> reviewer_id)
);
create index kyc_cases_user_idx on public.kyc_cases (user_id, status, created_at);
create index kyc_cases_review_idx on public.kyc_cases (status, next_review_at);

create table public.kyc_documents (
  id              uuid primary key default gen_random_uuid(),
  case_id         uuid not null references public.kyc_cases(id),
  storage_object_key text,
  provider_ref    text,
  document_type   text not null,
  issuing_country char(2),
  issued_at       date,
  expires_at      date,
  sha256          text,
  uploaded_at     timestamptz not null default now(),
  retention_until timestamptz,
  delete_state    text not null default 'retained' check (delete_state in ('retained','scheduled','deleted')),
  access_class    text not null default 'restricted',
  created_at      timestamptz not null default now(),
  check (storage_object_key is not null or provider_ref is not null)
);
create index kyc_documents_case_idx on public.kyc_documents (case_id);
create index kyc_documents_retention_idx on public.kyc_documents (retention_until, delete_state);

create table public.payout_destinations (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references auth.users(id),
  country_code       char(2) not null references public.countries(code),
  provider_code      text not null,
  destination_token  text not null,            -- provider token only; never raw credentials
  destination_type   text not null check (destination_type in ('mobile_money','bank_account','wallet')),
  masked_label       text not null,
  holder_name_match  text,
  verification_state text not null default 'pending' check (verification_state in ('pending','verified','failed')),
  verified_at        timestamptz,
  status             text not null default 'active' check (status in ('active','revoked')),
  created_at         timestamptz not null default now(),
  revoked_at         timestamptz,
  unique (provider_code, destination_token)
);
create index payout_destinations_user_idx on public.payout_destinations (user_id, status);

-- ---------- advertisers, campaigns, tasks ----------
create table public.advertisers (
  id                     uuid primary key default gen_random_uuid(),
  legal_name             text not null,
  trading_name           text,
  registration_country   char(2) not null references public.countries(code),
  registration_number    text not null,
  tax_id_ref             text,
  status                 text not null default 'pending' check (status in ('pending','more_information','approved','rejected','suspended')),
  kyb_provider           text,
  kyb_case_ref           text,
  risk_tier              text not null default 'standard' check (risk_tier in ('low','standard','high')),
  beneficial_ownership_status text not null default 'not_provided',
  created_at             timestamptz not null default now(),
  reviewed_at            timestamptz,
  reviewer_id            uuid,
  unique (registration_country, registration_number)
);
create index advertisers_status_idx on public.advertisers (status, created_at);

create table public.advertiser_members (
  advertiser_id uuid not null references public.advertisers(id),
  user_id       uuid not null references auth.users(id),
  role          text not null default 'member' check (role in ('owner','admin','member','viewer')),
  invited_by    uuid,
  accepted_at   timestamptz,
  revoked_at    timestamptz,
  created_at    timestamptz not null default now(),
  primary key (advertiser_id, user_id)
);
create index advertiser_members_user_idx on public.advertiser_members (user_id, revoked_at);

create table public.campaigns (
  id                 uuid primary key default gen_random_uuid(),
  advertiser_id      uuid not null references public.advertisers(id),
  country_code       char(2) not null references public.countries(code),
  internal_name      text not null,
  objective          text not null,
  state              text not null default 'draft' check (state in
                       ('draft','in_review','approved','active','paused','exhausted','ended','rejected')),
  current_version_id uuid,
  starts_at          timestamptz,
  ends_at            timestamptz,
  created_by         uuid not null,
  approved_by        uuid,
  paused_reason      text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  check (ends_at is null or starts_at is null or ends_at > starts_at)
);
create index campaigns_adv_state_idx on public.campaigns (advertiser_id, state);
create index campaigns_state_dates_idx on public.campaigns (state, starts_at, ends_at);
create trigger campaigns_updated before update on public.campaigns
  for each row execute function public.set_updated_at();

create table public.campaign_versions (
  id                 uuid primary key default gen_random_uuid(),
  campaign_id        uuid not null references public.campaigns(id),
  version            int  not null check (version >= 1),
  country_code       char(2) not null references public.countries(code),
  task_type          text not null check (task_type in ('survey_answers','provider_callback','manual_review')),
  title              text not null,
  instructions       text not null,
  criteria_json      jsonb not null default '{}'::jsonb,
  verification_rule_version text not null default 'v1',
  reward_currency    char(3) not null references public.currencies(code),
  reward_amount_minor bigint not null check (reward_amount_minor >= 0),
  fee_minor          bigint not null default 0 check (fee_minor >= 0),
  advertiser_charge_minor bigint not null check (advertiser_charge_minor >= 0),
  points_awarded     int check (points_awarded is null or points_awarded >= 0),
  points_rule_version text,
  max_outcomes       int not null check (max_outcomes > 0),
  time_limit_minutes int not null default 60 check (time_limit_minutes between 1 and 10080),
  privacy_notice_version text not null,
  terms_version      text not null,
  moderation_status  text not null default 'draft' check (moderation_status in ('draft','submitted','approved','rejected')),
  valid_from         timestamptz not null default now(),
  valid_to           timestamptz,
  created_by         uuid not null,
  approved_by        uuid,
  approved_at        timestamptz,
  content_hash       text,
  created_at         timestamptz not null default now(),
  unique (campaign_id, version),
  -- campaign charge is reward R + fee F (blueprint 5.2)
  check (advertiser_charge_minor = reward_amount_minor + fee_minor),
  check (valid_to is null or valid_to > valid_from),
  check (moderation_status <> 'approved' or (approved_by is not null and approved_at is not null and content_hash is not null)),
  check (approved_by is null or approved_by <> created_by)       -- cannot approve own submission
);
create index campaign_versions_status_idx on public.campaign_versions (country_code, moderation_status, valid_from, valid_to);
alter table public.campaigns add constraint campaigns_current_version_fk
  foreign key (current_version_id) references public.campaign_versions(id);

-- Approved versions are immutable (FR-06).
create or replace function public.campaign_versions_guard() returns trigger
language plpgsql as $$
declare v_country char(2);
begin
  if tg_op = 'DELETE' then
    if old.moderation_status = 'approved' then
      raise exception 'IMMUTABLE_RECORD: approved campaign version cannot be deleted' using errcode = 'P0001';
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    select country_code into v_country from public.campaigns where id = new.campaign_id;
    if v_country is distinct from new.country_code then
      raise exception 'COUNTRY_MISMATCH' using errcode = 'P0001';
    end if;
    return new;
  end if;
  if old.moderation_status = 'approved' then
    raise exception 'IMMUTABLE_RECORD: approved campaign version is immutable' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger campaign_versions_guard before insert or update or delete on public.campaign_versions
  for each row execute function public.campaign_versions_guard();

create table public.campaign_funding_events (
  id               uuid primary key default gen_random_uuid(),
  campaign_id      uuid not null references public.campaigns(id),
  advertiser_id    uuid not null references public.advertisers(id),
  kind             text not null default 'funding' check (kind in ('funding','refund')),
  provider_code    text not null,
  provider_intent_ref text,
  provider_txn_ref text,
  amount_minor     bigint not null check (amount_minor > 0),
  currency         char(3) not null references public.currencies(code),
  fee_minor        bigint not null default 0 check (fee_minor >= 0),
  status           text not null default 'intent' check (status in ('intent','settled','failed','reversed')),
  settled_at       timestamptz,
  fx_trade_id      uuid,
  raw_event_hash   text,
  idempotency_key  text not null unique,
  reversal_of      uuid references public.campaign_funding_events(id),
  approved_by      uuid,
  requested_by     uuid,
  journal_id       uuid,
  created_at       timestamptz not null default now(),
  check (approved_by is null or requested_by is null or approved_by <> requested_by)
);
create unique index funding_provider_txn_uq on public.campaign_funding_events (provider_code, provider_txn_ref)
  where provider_txn_ref is not null;
create unique index funding_provider_intent_uq on public.campaign_funding_events (provider_code, provider_intent_ref)
  where provider_intent_ref is not null;
create index funding_campaign_idx on public.campaign_funding_events (campaign_id, status, created_at);

create table public.campaign_budget_reservations (
  id              uuid primary key default gen_random_uuid(),
  campaign_id     uuid not null references public.campaigns(id),
  version_id      uuid not null references public.campaign_versions(id),
  assignment_id   uuid,
  amount_minor    bigint not null check (amount_minor >= 0),
  currency        char(3) not null references public.currencies(code),
  state           text not null default 'reserved' check (state in ('reserved','consumed','released')),
  reserved_at     timestamptz not null default now(),
  expires_at      timestamptz not null,
  consumed_at     timestamptz,
  released_at     timestamptz,
  source_event_key text not null unique,
  created_at      timestamptz not null default now(),
  check ((state = 'consumed') = (consumed_at is not null)),
  check ((state = 'released') = (released_at is not null))
);
create index reservations_campaign_state_idx on public.campaign_budget_reservations (campaign_id, state, expires_at);
create unique index reservations_assignment_uq on public.campaign_budget_reservations (assignment_id) where assignment_id is not null;

create table public.task_assignments (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references auth.users(id),
  campaign_id      uuid not null references public.campaigns(id),
  version_id       uuid not null references public.campaign_versions(id),
  country_code     char(2) not null references public.countries(code),
  reservation_id   uuid not null references public.campaign_budget_reservations(id),
  status           text not null default 'assigned' check (status in
                     ('assigned','submitted','settled','rejected','expired','cancelled')),
  assigned_at      timestamptz not null default now(),
  expires_at       timestamptz not null,
  started_at       timestamptz,
  submitted_at     timestamptz,
  verified_at      timestamptz,
  -- snapshot of disclosed terms (FR-06)
  reward_amount_minor bigint not null check (reward_amount_minor >= 0),
  reward_currency  char(3) not null references public.currencies(code),
  points_awarded   int,
  points_rule_version text,
  terms_snapshot   jsonb not null,
  idempotency_key  text not null,
  created_at       timestamptz not null default now(),
  unique (user_id, idempotency_key)
);
alter table public.campaign_budget_reservations
  add constraint reservations_assignment_fk foreign key (assignment_id) references public.task_assignments(id)
  deferrable initially deferred;
-- one live/settled assignment per user per campaign version
create unique index assignment_one_per_user_version on public.task_assignments (user_id, version_id)
  where status in ('assigned','submitted','settled');
create index assignments_user_idx on public.task_assignments (user_id, status, assigned_at);
create index assignments_campaign_idx on public.task_assignments (campaign_id, status);
create index assignments_expiry_idx on public.task_assignments (expires_at) where status = 'assigned';

create table public.task_submissions (
  id              uuid primary key default gen_random_uuid(),
  assignment_id   uuid not null unique references public.task_assignments(id),
  user_id         uuid not null references auth.users(id),
  submitted_at    timestamptz not null default now(),
  evidence_refs   jsonb not null default '{}'::jsonb,
  evidence_hash   text not null,
  client_build    text,
  risk_signals_ref text,
  status          text not null default 'verification_pending' check (status in
                    ('submitted','verification_pending','verified','rejected','needs_review')),
  verifier_code   text,
  verifier_ref    text,
  verification_rule_version text,
  reason_code     text,
  decided_at      timestamptz,
  reviewer_id     uuid,
  created_at      timestamptz not null default now()
);
create index submissions_status_idx on public.task_submissions (status, created_at);
create index submissions_user_idx on public.task_submissions (user_id, submitted_at);

-- ledger_journals is created in 0002 (needed by reward_awards FK), so reward_awards lives there as well.
