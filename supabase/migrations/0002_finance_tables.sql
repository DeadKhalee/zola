-- =====================================================================
-- 0002_finance_tables.sql : ledger, awards, payouts, memberships,
-- reconciliation, risk, audit, outbox (blueprint 5, 10.3-10.5)
-- =====================================================================

-- ---------- ledger ----------
create table public.ledger_accounts (
  id              uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  code            text not null,
  account_type    text not null check (account_type in ('asset','liability','revenue','expense')),
  currency        char(3) not null references public.currencies(code),
  owner_type      text not null default 'platform' check (owner_type in ('platform','user','advertiser','provider')),
  owner_id        uuid,
  campaign_id     uuid references public.campaigns(id),
  provider_code   text,
  status          text not null default 'open' check (status in ('open','closed')),
  created_at      timestamptz not null default now()
);
create unique index ledger_accounts_uq on public.ledger_accounts (
  legal_entity_id, code, currency,
  coalesce(owner_id, '00000000-0000-0000-0000-000000000000'::uuid),
  coalesce(campaign_id, '00000000-0000-0000-0000-000000000000'::uuid),
  coalesce(provider_code, ''));
create index ledger_accounts_owner_idx on public.ledger_accounts (owner_type, owner_id, currency);
create index ledger_accounts_campaign_idx on public.ledger_accounts (campaign_id, currency);

create table public.fx_trades (
  id                   uuid primary key default gen_random_uuid(),
  provider_code        text not null,
  provider_trade_ref   text not null unique,
  quote_ref            text,
  source_amount_minor  bigint not null check (source_amount_minor > 0),
  source_currency      char(3) not null references public.currencies(code),
  target_amount_minor  bigint not null check (target_amount_minor > 0),
  target_currency      char(3) not null references public.currencies(code),
  actual_rate_numeric  numeric(20,10) not null check (actual_rate_numeric > 0),
  fee_minor            bigint not null default 0 check (fee_minor >= 0),
  fee_currency         char(3) references public.currencies(code),
  quoted_at            timestamptz,
  executed_at          timestamptz not null,
  settled_at           timestamptz,
  direction            text not null,
  status               text not null default 'executed' check (status in ('executed','settled','reversed')),
  reversal_of          uuid references public.fx_trades(id),
  evidence_ref         text not null,           -- only provider-executed trades; no manual rate
  created_at           timestamptz not null default now(),
  check (source_currency <> target_currency)
);
create index fx_trades_exec_idx on public.fx_trades (executed_at, source_currency, target_currency, status);

create table public.ledger_journals (
  id              uuid primary key default gen_random_uuid(),
  legal_entity_id uuid not null references public.legal_entities(id),
  source_type     text not null,
  source_id       text not null,
  event_key       text not null unique,                  -- idempotency
  currency        char(3) not null references public.currencies(code),
  state           text not null default 'posted' check (state = 'posted'),
  effective_at    timestamptz not null default now(),
  posted_at       timestamptz not null default now(),
  reversal_of     uuid references public.ledger_journals(id),
  fx_trade_id     uuid references public.fx_trades(id),
  actor_type      text not null check (actor_type in ('system','user','staff','provider')),
  actor_id        uuid,
  reason_code     text not null,
  request_id      text,
  txid            bigint not null default txid_current(),
  created_at      timestamptz not null default now()
);
create index ledger_journals_source_idx on public.ledger_journals (source_type, source_id);
create index ledger_journals_posted_idx on public.ledger_journals (posted_at, currency);
create index ledger_journals_reversal_idx on public.ledger_journals (reversal_of);

create table public.ledger_lines (
  id          uuid primary key default gen_random_uuid(),
  journal_id  uuid not null references public.ledger_journals(id),
  account_id  uuid not null references public.ledger_accounts(id),
  currency    char(3) not null references public.currencies(code),
  debit_minor  bigint not null default 0 check (debit_minor >= 0),
  credit_minor bigint not null default 0 check (credit_minor >= 0),
  owner_type  text,
  owner_id    uuid,
  campaign_id uuid,
  created_at  timestamptz not null default now(),
  check ((debit_minor > 0) <> (credit_minor > 0))        -- exactly one side positive
);
create index ledger_lines_journal_idx on public.ledger_lines (journal_id, account_id);
create index ledger_lines_owner_idx on public.ledger_lines (owner_type, owner_id, currency);
create index ledger_lines_campaign_idx on public.ledger_lines (campaign_id, currency);

-- Cached read model; rebuildable from lines (verified by verify_ledger_balances()).
create table public.ledger_balances (
  account_id      uuid primary key references public.ledger_accounts(id),
  currency        char(3) not null,
  balance_minor   bigint not null default 0,         -- in the account's normal-balance direction
  last_journal_id uuid,
  updated_at      timestamptz not null default now()
);

-- Immutability + same-transaction guards
create or replace function public.ledger_journal_guard() returns trigger
language plpgsql as $$
begin
  raise exception 'IMMUTABLE_RECORD: ledger journals cannot be % ; post a linked reversal', tg_op using errcode = 'P0001';
end $$;
create trigger ledger_journals_immutable before update or delete on public.ledger_journals
  for each row execute function public.ledger_journal_guard();
create trigger ledger_journals_no_truncate before truncate on public.ledger_journals
  for each statement execute function public.ledger_journal_guard();

create or replace function public.ledger_line_guard() returns trigger
language plpgsql as $$
declare j record; a record;
begin
  if tg_op <> 'INSERT' then
    raise exception 'IMMUTABLE_RECORD: ledger lines cannot be %', tg_op using errcode = 'P0001';
  end if;
  select currency, txid into j from public.ledger_journals where id = new.journal_id;
  if j.txid is distinct from txid_current() then
    raise exception 'IMMUTABLE_RECORD: lines may only be added in the journal''s posting transaction' using errcode = 'P0001';
  end if;
  select currency, status into a from public.ledger_accounts where id = new.account_id;
  if a.currency <> new.currency or j.currency <> new.currency then
    raise exception 'CURRENCY_MISMATCH' using errcode = 'P0001';
  end if;
  if a.status <> 'open' then
    raise exception 'ACCOUNT_CLOSED' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger ledger_lines_guard before insert or update or delete on public.ledger_lines
  for each row execute function public.ledger_line_guard();
create trigger ledger_lines_no_truncate before truncate on public.ledger_lines
  for each statement execute function public.ledger_journal_guard();

-- Deferred backstop: every journal must balance (per its single currency) at commit.
create or replace function public.ledger_balance_check() returns trigger
language plpgsql as $$
declare d bigint; c bigint; n int;
begin
  select coalesce(sum(debit_minor),0), coalesce(sum(credit_minor),0), count(*)
    into d, c, n from public.ledger_lines where journal_id = new.journal_id;
  if d <> c or n < 2 then
    raise exception 'LEDGER_UNBALANCED: journal % debits=% credits=% lines=%', new.journal_id, d, c, n using errcode = 'P0001';
  end if;
  return null;
end $$;
create constraint trigger ledger_lines_balanced after insert on public.ledger_lines
  deferrable initially deferred for each row execute function public.ledger_balance_check();

-- Maker-checker manual adjustments (blueprint 5.3)
create table public.manual_adjustments (
  id            uuid primary key default gen_random_uuid(),
  currency      char(3) not null references public.currencies(code),
  lines         jsonb not null,
  reason_code   text not null,
  reason_text   text not null,
  evidence_ref  text not null,
  related_exception_id uuid,
  state         text not null default 'proposed' check (state in ('proposed','approved','rejected')),
  proposed_by   uuid not null,
  approved_by   uuid,
  journal_id    uuid references public.ledger_journals(id),
  created_at    timestamptz not null default now(),
  decided_at    timestamptz,
  check (approved_by is null or approved_by <> proposed_by)
);

-- ---------- rewards ----------
create table public.reward_awards (
  id                uuid primary key default gen_random_uuid(),
  assignment_id     uuid not null unique references public.task_assignments(id),
  user_id           uuid not null references auth.users(id),
  campaign_id       uuid not null references public.campaigns(id),
  amount_minor      bigint not null check (amount_minor >= 0),
  currency          char(3) not null references public.currencies(code),
  points_awarded    int,
  points_rule_version text,
  ledger_journal_id uuid not null unique references public.ledger_journals(id),
  awarded_at        timestamptz not null default now(),
  source_event_id   text not null unique,
  created_at        timestamptz not null default now()
);
create index reward_awards_user_idx on public.reward_awards (user_id, awarded_at);
create index reward_awards_campaign_idx on public.reward_awards (campaign_id, awarded_at);
create trigger reward_awards_immutable before update or delete on public.reward_awards
  for each row execute function public.reject_mutation();

-- ---------- memberships (separate from rewards, AC-08/09) ----------
create table public.membership_products (
  id                   uuid primary key default gen_random_uuid(),
  code                 text not null,
  version              int not null default 1,
  display_name         text not null,
  feature_entitlements jsonb not null default '{}'::jsonb,
  price_minor          bigint not null check (price_minor >= 0),
  currency             char(3) not null references public.currencies(code),
  billing_period       text not null check (billing_period in ('one_time','monthly','yearly')),
  term_days            int not null check (term_days > 0),
  renewal_rule         text not null,
  cancellation_rule    text not null,
  refund_rule          text not null,
  country_code         char(2) not null references public.countries(code),
  active_from          timestamptz not null default now(),
  active_to            timestamptz,
  published_at         timestamptz,
  created_at           timestamptz not null default now(),
  unique (code, version),
  -- no earning / reward multiplier / task volume / withdrawal / payout priority entitlement
  constraint membership_no_earning_features check (not (feature_entitlements ?| array[
    'earning','earnings','reward','reward_multiplier','multiplier','task_volume','task_access','task_limit',
    'withdrawal','withdrawal_limit','payout_priority','payout_speed','priority'])),
  constraint membership_features_are_object check (jsonb_typeof(feature_entitlements) = 'object')
);
create or replace function public.membership_products_guard() returns trigger
language plpgsql as $$
begin
  if tg_op = 'DELETE' and old.published_at is not null then
    raise exception 'IMMUTABLE_RECORD: sold/published membership terms are immutable' using errcode = 'P0001';
  end if;
  if tg_op = 'UPDATE' and old.published_at is not null
     and (to_jsonb(new) - 'active_to') is distinct from (to_jsonb(old) - 'active_to') then
    raise exception 'IMMUTABLE_RECORD: published membership terms are immutable' using errcode = 'P0001';
  end if;
  return coalesce(new, old);
end $$;
create trigger membership_products_guard before update or delete on public.membership_products
  for each row execute function public.membership_products_guard();

create table public.memberships (
  id                     uuid primary key default gen_random_uuid(),
  user_id                uuid not null references auth.users(id),
  product_id             uuid not null references public.membership_products(id),
  provider_code          text not null,
  provider_subscription_ref text,
  state                  text not null default 'pending' check (state in ('pending','active','cancelled','expired','failed')),
  starts_at              timestamptz,
  ends_at                timestamptz,
  auto_renew             boolean not null default false,
  cancelled_at           timestamptz,
  cancellation_reason    text,
  purchase_journal_id    uuid references public.ledger_journals(id),
  created_at             timestamptz not null default now()
);
create unique index memberships_provider_sub_uq on public.memberships (provider_code, provider_subscription_ref)
  where provider_subscription_ref is not null;
create unique index memberships_one_active on public.memberships (user_id, product_id) where state in ('pending','active');
create index memberships_user_idx on public.memberships (user_id, state, ends_at);

create table public.membership_payments (
  id               uuid primary key default gen_random_uuid(),
  membership_id    uuid not null references public.memberships(id),
  provider_code    text not null,
  provider_ref     text,
  amount_minor     bigint not null check (amount_minor >= 0),
  currency         char(3) not null references public.currencies(code),
  tax_minor        bigint not null default 0 check (tax_minor >= 0),
  fee_minor        bigint not null default 0 check (fee_minor >= 0),
  state            text not null default 'pending' check (state in ('pending','settled','failed','refunded')),
  paid_at          timestamptz,
  refunded_minor   bigint not null default 0 check (refunded_minor >= 0),
  recognized_minor bigint not null default 0 check (recognized_minor >= 0),
  idempotency_key  text not null unique,
  ledger_journal_id uuid references public.ledger_journals(id),
  created_at       timestamptz not null default now(),
  check (tax_minor <= amount_minor)
);
create unique index membership_payments_provider_uq on public.membership_payments (provider_code, provider_ref)
  where provider_ref is not null;
create index membership_payments_membership_idx on public.membership_payments (membership_id, state);

-- ---------- payouts ----------
create table public.payout_quotes (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references auth.users(id),
  destination_id   uuid not null references public.payout_destinations(id),
  market_code      char(2) not null references public.countries(code),
  provider_code    text not null,
  provider_config_id uuid not null references public.provider_configs(id),
  amount_minor     bigint not null check (amount_minor > 0),
  fee_minor        bigint not null check (fee_minor >= 0),
  net_amount_minor bigint not null check (net_amount_minor > 0),
  currency         char(3) not null references public.currencies(code),
  timing_text      text not null,
  disclosure_version text not null,
  idempotency_key  text not null,
  expires_at       timestamptz not null,
  consumed_at      timestamptz,
  created_at       timestamptz not null default now(),
  unique (user_id, idempotency_key),
  check (net_amount_minor = amount_minor - fee_minor)
);

create table public.payout_requests (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references auth.users(id),
  destination_id   uuid not null references public.payout_destinations(id),
  market_code      char(2) not null references public.countries(code),
  provider_code    text not null,
  amount_minor     bigint not null check (amount_minor > 0),     -- gross debited from participant
  currency         char(3) not null references public.currencies(code),
  fee_minor        bigint not null check (fee_minor >= 0),
  net_amount_minor bigint not null check (net_amount_minor > 0),
  quote_id         uuid not null unique references public.payout_quotes(id),
  disclosure_version text not null,
  state            text not null default 'requested' check (state in
                     ('requested','screening','queued','submitted','processing','paid','failed','returned','cancelled')),
  requested_at     timestamptz not null default now(),
  accepted_at      timestamptz,
  paid_at          timestamptz,
  settled_at       timestamptz,
  failed_at        timestamptz,
  provider_txn_ref text,
  failure_code_safe text,
  idempotency_key  text not null unique,
  journal_id       uuid references public.ledger_journals(id),
  settlement_journal_id uuid references public.ledger_journals(id),
  created_at       timestamptz not null default now(),
  check (net_amount_minor = amount_minor - fee_minor)
);
create index payout_requests_user_idx on public.payout_requests (user_id, requested_at);
create index payout_requests_state_idx on public.payout_requests (state, requested_at);
create unique index payout_requests_provider_txn_uq on public.payout_requests (provider_code, provider_txn_ref)
  where provider_txn_ref is not null;

create or replace function public.payout_transition_allowed(p_from text, p_to text) returns boolean
language sql immutable as $$
  select (p_from, p_to) in (
    ('requested','screening'), ('requested','cancelled'),
    ('screening','queued'), ('screening','cancelled'),
    ('queued','submitted'), ('queued','cancelled'),
    ('submitted','processing'), ('submitted','paid'), ('submitted','failed'),
    ('processing','paid'), ('processing','failed'),
    ('paid','returned'), ('processing','returned')
  ) $$;

create or replace function public.payout_state_guard() returns trigger
language plpgsql as $$
begin
  if new.state <> old.state and not public.payout_transition_allowed(old.state, new.state) then
    raise exception 'INVALID_PAYOUT_TRANSITION: % -> %', old.state, new.state using errcode = 'P0001';
  end if;
  if (new.amount_minor, new.fee_minor, new.net_amount_minor, new.currency, new.quote_id, new.user_id, new.destination_id)
     is distinct from
     (old.amount_minor, old.fee_minor, old.net_amount_minor, old.currency, old.quote_id, old.user_id, old.destination_id) then
    raise exception 'IMMUTABLE_RECORD: accepted payout terms cannot change' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger payout_state_guard before update on public.payout_requests
  for each row execute function public.payout_state_guard();

create table public.payout_state_history (
  id          uuid primary key default gen_random_uuid(),
  payout_id   uuid not null references public.payout_requests(id),
  from_state  text,
  to_state    text not null,
  actor_type  text not null,
  actor_id    uuid,
  reason      text,
  created_at  timestamptz not null default now()
);
create index payout_state_history_idx on public.payout_state_history (payout_id, created_at);

create table public.payout_attempts (
  id                  uuid primary key default gen_random_uuid(),
  payout_id           uuid not null references public.payout_requests(id),
  attempt_no          int not null,
  provider_request_ref text not null,
  provider_txn_ref    text,
  status              text not null default 'sent' check (status in ('sent','accepted','unknown','rejected','failed')),
  request_hash        text,
  response_hash       text,
  submitted_at        timestamptz not null default now(),
  response_at         timestamptz,
  retry_after         timestamptz,
  error_class         text,
  provider_fee_minor  bigint,
  unique (payout_id, attempt_no)
);
create unique index payout_attempts_txn_uq on public.payout_attempts (provider_txn_ref) where provider_txn_ref is not null;

-- ---------- provider webhooks / reconciliation ----------
create table public.provider_webhook_events (
  id               uuid primary key default gen_random_uuid(),
  provider_code    text not null,
  provider_event_id text not null,
  event_type       text not null,
  external_ref     text,
  signature_valid  boolean not null,
  received_at      timestamptz not null default now(),
  event_at         timestamptz,
  body_hash        text not null,
  payload          jsonb,                       -- normalized, minimized; restricted
  processing_state text not null default 'received' check (processing_state in
                     ('received','processing','processed','ignored','failed')),
  processed_at     timestamptz,
  failure_code     text,
  correlation_id   text,
  unique (provider_code, provider_event_id)
);
create index webhook_state_idx on public.provider_webhook_events (processing_state, received_at);
create index webhook_extref_idx on public.provider_webhook_events (external_ref);

create table public.reconciliation_runs (
  id              uuid primary key default gen_random_uuid(),
  provider_code   text not null,
  account_ref     text not null,
  currency        char(3) not null references public.currencies(code),
  period_start    timestamptz not null,
  period_end      timestamptz not null,
  opening_minor   bigint not null,
  closing_minor   bigint not null,
  source_file_hash text not null,
  imported_by     uuid not null,
  state           text not null default 'open' check (state in ('open','matched','closed')),
  matched_count   int not null default 0,
  exception_count int not null default 0,
  variance_minor  bigint not null default 0,
  variance_note   text,
  approved_by     uuid,
  closed_at       timestamptz,
  created_at      timestamptz not null default now(),
  unique (provider_code, account_ref, period_start, period_end, source_file_hash),
  check (approved_by is null or approved_by <> imported_by),
  check (period_end > period_start)
);

create table public.reconciliation_items (
  id                    uuid primary key default gen_random_uuid(),
  run_id                uuid not null references public.reconciliation_runs(id),
  provider_line_ref     text not null,
  internal_resource_type text,
  internal_resource_id  uuid,
  direction             text not null check (direction in ('in','out','fee','refund')),
  amount_minor          bigint not null check (amount_minor >= 0),
  fee_minor             bigint not null default 0,
  currency              char(3) not null references public.currencies(code),
  settlement_at         timestamptz,
  match_state           text not null default 'unmatched' check (match_state in
                          ('unmatched','matched','missing_internal','missing_provider','mismatch','duplicate','stale','unclassified')),
  exception_code        text,
  assigned_to           uuid,
  due_at                timestamptz,
  resolution_ref        text,
  resolved_at           timestamptz,
  approved_by           uuid,
  created_at            timestamptz not null default now(),
  unique (run_id, provider_line_ref)
);
create index recon_items_state_idx on public.reconciliation_items (run_id, match_state);

-- ---------- risk, support, audit, reliability ----------
create table public.risk_cases (
  id               uuid primary key default gen_random_uuid(),
  subject_type     text not null check (subject_type in ('user','advertiser','campaign','payout','provider')),
  subject_id       uuid not null,
  category         text not null,
  severity         text not null check (severity in ('low','medium','high','critical')),
  state            text not null default 'open' check (state in ('open','in_review','escalated','closed')),
  owner_id         uuid,
  opened_at        timestamptz not null default now(),
  due_at           timestamptz,
  closed_at        timestamptz,
  decision_code    text,
  reason           text not null,
  evidence_refs    jsonb not null default '[]'::jsonb,
  second_approver_id uuid,
  next_review_at   timestamptz,
  created_at       timestamptz not null default now(),
  check (second_approver_id is null or second_approver_id <> owner_id)
);
create index risk_cases_state_idx on public.risk_cases (state, severity, due_at);
create index risk_cases_subject_idx on public.risk_cases (subject_type, subject_id, state);

create table public.risk_holds (
  id            uuid primary key default gen_random_uuid(),
  subject_type  text not null check (subject_type in ('user','advertiser','campaign','payout')),
  subject_id    uuid not null,
  scope         text not null check (scope in ('tasks','payout','membership','reward','all','funding')),
  reason_code   text not null,
  case_id       uuid not null references public.risk_cases(id),
  imposed_by    uuid,                          -- null = automated rule
  imposed_at    timestamptz not null default now(),
  review_at     timestamptz not null,          -- every hold has a review date (AC-19)
  expires_at    timestamptz,
  released_by   uuid,
  released_at   timestamptz,
  release_reason text,
  safe_message  text not null default 'We need to complete a routine check before this action can proceed.',
  created_at    timestamptz not null default now()
);
create index risk_holds_subject_idx on public.risk_holds (subject_type, subject_id, released_at);
create index risk_holds_review_idx on public.risk_holds (review_at) where released_at is null;

create table public.support_cases (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid references auth.users(id),
  advertiser_id uuid references public.advertisers(id),
  category      text not null check (category in ('payout','task','kyc','membership','complaint','appeal','data_request','other')),
  priority      text not null default 'normal' check (priority in ('low','normal','high','urgent')),
  state         text not null default 'open' check (state in ('open','in_progress','waiting_user','resolved','closed')),
  subject       text not null,
  assigned_to   uuid,
  opened_at     timestamptz not null default now(),
  due_at        timestamptz,
  resolved_at   timestamptz,
  outcome_code  text,
  related_resource_type text,
  related_resource_id   uuid,
  privacy_class text not null default 'standard',
  created_at    timestamptz not null default now(),
  check (user_id is not null or advertiser_id is not null)
);
create index support_cases_state_idx on public.support_cases (state, priority, due_at);
create index support_cases_user_idx on public.support_cases (user_id, opened_at);

-- Tamper-evident hash chain
create table public.admin_audit_events (
  id            uuid primary key default gen_random_uuid(),
  seq           bigint generated always as identity unique,
  actor_user_id uuid,
  actor_role    text,
  action        text not null,
  resource_type text not null,
  resource_id   text,
  before_hash   text,
  after_hash    text,
  reason_code   text,
  approval_ref  text,
  request_id    text,
  ip_hash       text,
  previous_hash text,
  row_hash      text not null,
  created_at    timestamptz not null default now()
);
create index audit_resource_idx on public.admin_audit_events (resource_type, resource_id, created_at);
create index audit_actor_idx on public.admin_audit_events (actor_user_id, created_at);
create index audit_action_idx on public.admin_audit_events (action, created_at);
create trigger audit_immutable before update or delete on public.admin_audit_events
  for each row execute function public.reject_mutation();
create trigger audit_no_truncate before truncate on public.admin_audit_events
  for each statement execute function public.ledger_journal_guard();

create table public.idempotency_keys (
  id                 uuid primary key default gen_random_uuid(),
  principal_type     text not null,
  principal_id       text not null,
  operation          text not null,
  key                text not null,
  request_hash       text not null,
  response_status    int,
  response_body      jsonb,
  response_resource_id text,
  created_at         timestamptz not null default now(),
  expires_at         timestamptz not null default (now() + interval '90 days'),
  unique (principal_type, principal_id, operation, key)
);
create index idempotency_expiry_idx on public.idempotency_keys (expires_at);

create table public.outbox_events (
  id              uuid primary key default gen_random_uuid(),
  event_type      text not null,
  aggregate_type  text not null,
  aggregate_id    uuid,
  payload         jsonb not null default '{}'::jsonb,
  idempotency_key text not null unique,
  state           text not null default 'pending' check (state in ('pending','leased','delivered','dead')),
  attempts        int not null default 0,
  available_at    timestamptz not null default now(),
  lease_until     timestamptz,
  delivered_at    timestamptz,
  last_error_class text,
  created_at      timestamptz not null default now()
);
create index outbox_claim_idx on public.outbox_events (state, available_at);
create index outbox_aggregate_idx on public.outbox_events (aggregate_type, aggregate_id);

create table public.notifications (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users(id),
  template_code text not null,
  locale        text not null default 'en',
  channel       text not null default 'in_app' check (channel in ('in_app','email','sms','push')),
  related_resource_type text,
  related_resource_id   uuid,
  state         text not null default 'queued' check (state in ('queued','sent','failed','read')),
  queued_at     timestamptz not null default now(),
  sent_at       timestamptz,
  provider_ref  text,
  failure_class text
);
create index notifications_user_idx on public.notifications (user_id, queued_at);
