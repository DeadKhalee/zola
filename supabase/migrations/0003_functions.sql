-- =====================================================================
-- 0003_functions.sql : controlled SQL functions for atomic money/state ops
-- All SECURITY DEFINER with fixed search_path. EXECUTE is revoked from
-- anon/authenticated in 0004 and granted only to the backend role.
-- Errors: RAISE EXCEPTION '<STABLE_CODE>' (SQLSTATE P0001) — API maps codes.
-- =====================================================================

-- ---------- markets ----------
create or replace function public.market_capability(p_country char, p_cap text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((
    select case p_cap
      when 'registration' then registration_enabled
      when 'tasks' then tasks_enabled
      when 'reward_posting' then reward_posting_enabled
      when 'membership' then membership_enabled
      when 'funding' then advertiser_funding_enabled
      when 'payout' then payout_enabled
      when 'fx' then fx_enabled
      else false end
    from public.country_market_controls
    where country_code = p_country and state = 'approved'
      and effective_from <= now() and (effective_to is null or effective_to > now())
    order by version desc limit 1), false)
$$;

create or replace function public.market_current(p_country char) returns public.country_market_controls
language sql stable security definer set search_path = public, pg_temp as $$
  select * from public.country_market_controls
  where country_code = p_country and effective_from <= now() and (effective_to is null or effective_to > now())
  order by version desc limit 1
$$;

create or replace function public.market_propose_change(p_country char, p_changes jsonb, p_actor uuid, p_reason text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  insert into public.market_change_requests (country_code, changes, reason, proposed_by)
  values (p_country, p_changes, p_reason, p_actor) returning id into v_id;
  return v_id;
end $$;

create or replace function public.market_approve_change(p_request uuid, p_approver uuid)
returns int language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.market_change_requests; cur public.country_market_controls; v_next int; c jsonb;
begin
  select * into r from public.market_change_requests where id = p_request for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if r.status <> 'proposed' then raise exception 'REQUEST_NOT_PENDING'; end if;
  if r.proposed_by = p_approver then raise exception 'DUAL_CONTROL_REQUIRED'; end if;
  select * into cur from public.country_market_controls
    where country_code = r.country_code and effective_to is null for update;
  v_next := coalesce(cur.version, 0) + 1;
  c := r.changes;
  if cur.country_code is not null then
    update public.country_market_controls set effective_to = now()
      where country_code = cur.country_code and version = cur.version;
  end if;
  insert into public.country_market_controls (
    country_code, version, state, registration_enabled, tasks_enabled, reward_posting_enabled,
    membership_enabled, advertiser_funding_enabled, payout_enabled, fx_enabled, payout_currency,
    provider_config_id, effective_from, legal_review_ref, approval_ticket, reviewed_at,
    approved_by, proposed_by, updated_by)
  values (
    r.country_code, v_next,
    coalesce(c->>'state', cur.state, 'not_ready'),
    coalesce((c->>'registration_enabled')::boolean, cur.registration_enabled, false),
    coalesce((c->>'tasks_enabled')::boolean, cur.tasks_enabled, false),
    coalesce((c->>'reward_posting_enabled')::boolean, cur.reward_posting_enabled, false),
    coalesce((c->>'membership_enabled')::boolean, cur.membership_enabled, false),
    coalesce((c->>'advertiser_funding_enabled')::boolean, cur.advertiser_funding_enabled, false),
    coalesce((c->>'payout_enabled')::boolean, cur.payout_enabled, false),
    coalesce((c->>'fx_enabled')::boolean, cur.fx_enabled, false),
    coalesce(c->>'payout_currency', cur.payout_currency),
    coalesce((c->>'provider_config_id')::uuid, cur.provider_config_id),
    now(),
    coalesce(c->>'legal_review_ref', cur.legal_review_ref),
    coalesce(c->>'approval_ticket', cur.approval_ticket),
    now(), p_approver, r.proposed_by, p_approver);
  update public.market_change_requests
    set status = 'approved', approved_by = p_approver, decided_at = now(), resulting_version = v_next
    where id = p_request;
  return v_next;
end $$;

-- ---------- ledger ----------
create or replace function public.ledger_default_entity() returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select id from public.legal_entities order by created_at limit 1 $$;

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
    else null end $$;

create or replace function public.ledger_account(
  p_code text, p_currency char, p_owner_type text default 'platform', p_owner_id uuid default null,
  p_campaign uuid default null, p_provider text default null, p_entity uuid default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid; v_type text; v_entity uuid := coalesce(p_entity, public.ledger_default_entity());
begin
  v_type := public.ledger_code_type(p_code);
  if v_type is null then raise exception 'UNKNOWN_ACCOUNT_CODE'; end if;
  select id into v_id from public.ledger_accounts
   where legal_entity_id = v_entity and code = p_code and currency = p_currency
     and coalesce(owner_id, '00000000-0000-0000-0000-000000000000'::uuid) = coalesce(p_owner_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and coalesce(campaign_id, '00000000-0000-0000-0000-000000000000'::uuid) = coalesce(p_campaign, '00000000-0000-0000-0000-000000000000'::uuid)
     and coalesce(provider_code, '') = coalesce(p_provider, '');
  if found then return v_id; end if;
  insert into public.ledger_accounts (legal_entity_id, code, account_type, currency, owner_type, owner_id, campaign_id, provider_code)
  values (v_entity, p_code, v_type, p_currency, p_owner_type, p_owner_id, p_campaign, p_provider)
  on conflict do nothing returning id into v_id;
  if v_id is null then
    return public.ledger_account(p_code, p_currency, p_owner_type, p_owner_id, p_campaign, p_provider, v_entity);
  end if;
  return v_id;
end $$;

-- Serialises all postings / reservations touching one account.
create or replace function public.ledger_lock(p_account uuid) returns bigint
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_cur char(3); v_bal bigint;
begin
  select currency into v_cur from public.ledger_accounts where id = p_account;
  if v_cur is null then raise exception 'ACCOUNT_NOT_FOUND'; end if;
  insert into public.ledger_balances (account_id, currency) values (p_account, v_cur) on conflict do nothing;
  select balance_minor into v_bal from public.ledger_balances where account_id = p_account for update;
  return v_bal;
end $$;

create or replace function public.ledger_balance(p_account uuid) returns bigint
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select balance_minor from public.ledger_balances where account_id = p_account), 0) $$;

-- Core posting function. p_lines = [{"account_id":uuid,"debit":int,"credit":int}, ...]
create or replace function public.post_journal(
  p_source_type text, p_source_id text, p_event_key text, p_currency char, p_lines jsonb,
  p_actor_type text, p_actor_id uuid, p_reason text, p_request_id text,
  p_reversal_of uuid default null, p_fx_trade uuid default null, p_entity uuid default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_id uuid; v_entity uuid := coalesce(p_entity, public.ledger_default_entity());
  l jsonb; v_acct record; v_d bigint; v_c bigint; v_sum_d bigint := 0; v_sum_c bigint := 0;
  v_delta bigint; v_new bigint; v_ids uuid[];
begin
  select id into v_id from public.ledger_journals where event_key = p_event_key;
  if found then return v_id; end if;

  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) < 2 then
    raise exception 'LEDGER_INVALID_LINES';
  end if;

  -- lock accounts in deterministic order to avoid deadlocks
  select array_agg(distinct (e->>'account_id')::uuid order by (e->>'account_id')::uuid) into v_ids
    from jsonb_array_elements(p_lines) e;
  perform public.ledger_lock(a) from unnest(v_ids) a;

  -- re-check idempotency after taking locks (another tx may have posted the same event)
  select id into v_id from public.ledger_journals where event_key = p_event_key;
  if found then return v_id; end if;

  insert into public.ledger_journals (legal_entity_id, source_type, source_id, event_key, currency,
      reversal_of, fx_trade_id, actor_type, actor_id, reason_code, request_id)
  values (v_entity, p_source_type, p_source_id, p_event_key, p_currency,
      p_reversal_of, p_fx_trade, p_actor_type, p_actor_id, p_reason, p_request_id)
  returning id into v_id;

  for l in select * from jsonb_array_elements(p_lines) loop
    v_d := coalesce((l->>'debit')::bigint, 0);
    v_c := coalesce((l->>'credit')::bigint, 0);
    if (v_d > 0) = (v_c > 0) or v_d < 0 or v_c < 0 then raise exception 'LEDGER_INVALID_LINES'; end if;
    select * into v_acct from public.ledger_accounts where id = (l->>'account_id')::uuid;
    if not found or v_acct.legal_entity_id <> v_entity then raise exception 'ACCOUNT_NOT_FOUND'; end if;
    if v_acct.currency <> p_currency then raise exception 'CURRENCY_MISMATCH'; end if;
    insert into public.ledger_lines (journal_id, account_id, currency, debit_minor, credit_minor, owner_type, owner_id, campaign_id)
    values (v_id, v_acct.id, p_currency, v_d, v_c, v_acct.owner_type, v_acct.owner_id, v_acct.campaign_id);
    v_sum_d := v_sum_d + v_d; v_sum_c := v_sum_c + v_c;
    v_delta := case when v_acct.account_type in ('asset','expense') then v_d - v_c else v_c - v_d end;
    update public.ledger_balances set balance_minor = balance_minor + v_delta, last_journal_id = v_id, updated_at = now()
      where account_id = v_acct.id returning balance_minor into v_new;
    -- participant / campaign / in-flight liabilities can never go negative (AC-05)
    if v_acct.account_type = 'liability' and v_acct.owner_type in ('user','advertiser') and v_new < 0 then
      raise exception 'LEDGER_NEGATIVE_BALANCE';
    end if;
  end loop;
  if v_sum_d <> v_sum_c then raise exception 'LEDGER_UNBALANCED'; end if;
  return v_id;
exception when unique_violation then
  select id into v_id from public.ledger_journals where event_key = p_event_key;
  if v_id is null then raise; end if;
  return v_id;
end $$;

-- Reverse a journal (lines swapped) as a new linked journal.
create or replace function public.reverse_journal(p_journal uuid, p_event_key text, p_actor_type text,
  p_actor uuid, p_reason text, p_request_id text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare j public.ledger_journals; v_lines jsonb;
begin
  select * into j from public.ledger_journals where id = p_journal;
  if not found then raise exception 'NOT_FOUND'; end if;
  select jsonb_agg(jsonb_build_object('account_id', account_id, 'debit', credit_minor, 'credit', debit_minor))
    into v_lines from public.ledger_lines where journal_id = p_journal;
  return public.post_journal('reversal', p_journal::text, p_event_key, j.currency, v_lines,
    p_actor_type, p_actor, p_reason, p_request_id, p_journal, j.fx_trade_id, j.legal_entity_id);
end $$;

-- Verify the cached balances match the journal and each journal balances.
create or replace function public.verify_ledger_balances() returns table(kind text, ref uuid, detail text)
language sql stable security definer set search_path = public, pg_temp as $$
  select 'balance_drift'::text, a.id,
         format('cached=%s computed=%s', coalesce(b.balance_minor,0), coalesce(s.calc,0))
  from public.ledger_accounts a
  left join public.ledger_balances b on b.account_id = a.id
  left join lateral (
    select sum(case when a.account_type in ('asset','expense') then l.debit_minor - l.credit_minor
                    else l.credit_minor - l.debit_minor end) calc
    from public.ledger_lines l where l.account_id = a.id) s on true
  where coalesce(b.balance_minor,0) <> coalesce(s.calc,0)
  union all
  select 'journal_unbalanced', j.id, format('debit=%s credit=%s', sum(l.debit_minor), sum(l.credit_minor))
  from public.ledger_journals j join public.ledger_lines l on l.journal_id = j.id
  group by j.id having sum(l.debit_minor) <> sum(l.credit_minor)
$$;

-- ---------- audit ----------
create or replace function public.audit_write(
  p_actor uuid, p_role text, p_action text, p_resource_type text, p_resource_id text,
  p_before jsonb, p_after jsonb, p_reason text, p_approval text, p_request_id text, p_ip_hash text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_prev text; v_id uuid := gen_random_uuid(); v_bh text; v_ah text; v_hash text; v_now timestamptz := now();
begin
  perform pg_advisory_xact_lock(hashtext('zola_audit_chain'));
  select row_hash into v_prev from public.admin_audit_events order by seq desc limit 1;
  v_bh := case when p_before is null then null else encode(digest(p_before::text, 'sha256'), 'hex') end;
  v_ah := case when p_after is null then null else encode(digest(p_after::text, 'sha256'), 'hex') end;
  v_hash := encode(digest(concat_ws('|', coalesce(v_prev,''), v_id, coalesce(p_actor::text,''), coalesce(p_role,''),
      p_action, p_resource_type, coalesce(p_resource_id,''), coalesce(v_bh,''), coalesce(v_ah,''),
      coalesce(p_reason,''), coalesce(p_approval,''), coalesce(p_request_id,''), v_now::text), 'sha256'), 'hex');
  insert into public.admin_audit_events (id, actor_user_id, actor_role, action, resource_type, resource_id,
      before_hash, after_hash, reason_code, approval_ref, request_id, ip_hash, previous_hash, row_hash, created_at)
  values (v_id, p_actor, p_role, p_action, p_resource_type, p_resource_id, v_bh, v_ah, p_reason, p_approval,
      p_request_id, p_ip_hash, v_prev, v_hash, v_now);
  return v_id;
end $$;

-- ---------- outbox ----------
create or replace function public.outbox_enqueue(p_type text, p_agg_type text, p_agg uuid, p_payload jsonb,
  p_key text, p_available timestamptz default now()) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  insert into public.outbox_events (event_type, aggregate_type, aggregate_id, payload, idempotency_key, available_at)
  values (p_type, p_agg_type, p_agg, p_payload, p_key, p_available)
  on conflict (idempotency_key) do nothing returning id into v_id;
  return v_id;
end $$;

create or replace function public.outbox_claim(p_limit int, p_lease_seconds int default 60)
returns setof public.outbox_events language plpgsql security definer set search_path = public, pg_temp as $$
begin
  return query
  with c as (
    select id from public.outbox_events
    where (state = 'pending' and available_at <= now()) or (state = 'leased' and lease_until < now())
    order by available_at for update skip locked limit p_limit)
  update public.outbox_events o set state = 'leased', attempts = o.attempts + 1,
      lease_until = now() + make_interval(secs => p_lease_seconds)
    from c where o.id = c.id returning o.*;
end $$;

create or replace function public.outbox_complete(p_id uuid) returns void
language sql security definer set search_path = public, pg_temp as $$
  update public.outbox_events set state = 'delivered', delivered_at = now(), lease_until = null where id = p_id $$;

create or replace function public.outbox_fail(p_id uuid, p_error text, p_max_attempts int default 8) returns void
language sql security definer set search_path = public, pg_temp as $$
  update public.outbox_events set
    state = case when attempts >= p_max_attempts then 'dead' else 'pending' end,
    available_at = now() + make_interval(secs => least(3600, (power(2, attempts) * 5)::int)),
    lease_until = null, last_error_class = left(p_error, 200)
  where id = p_id $$;

-- ---------- eligibility gates ----------
create or replace function public.user_gate_check(p_user uuid, p_action text) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare p public.profiles; v_cap text; v_confirmed timestamptz;
begin
  select * into p from public.profiles where user_id = p_user;
  if not found or p.country_code is null then return 'PROFILE_INCOMPLETE'; end if;
  select email_confirmed_at into v_confirmed from auth.users where id = p_user;
  if v_confirmed is null then return 'EMAIL_UNVERIFIED'; end if;
  if p.account_state <> 'active' then return 'ACCOUNT_RESTRICTED'; end if;
  if p.date_of_birth is null then return 'PROFILE_INCOMPLETE'; end if;
  if p.date_of_birth > (current_date - interval '18 years') then return 'AGE_NOT_ELIGIBLE'; end if;
  v_cap := case p_action when 'tasks' then 'tasks' when 'payout' then 'payout'
                         when 'membership' then 'membership' when 'reward' then 'reward_posting'
                         else null end;
  if v_cap is null then raise exception 'UNKNOWN_GATE_ACTION'; end if;
  if not public.market_capability(p.country_code, v_cap) then
    return 'MARKET_' || upper(case when v_cap = 'reward_posting' then 'REWARD_POSTING' else v_cap end) || '_DISABLED';
  end if;
  if p_action in ('tasks','payout','reward') and not exists (
      select 1 from public.kyc_cases where user_id = p_user and status = 'approved'
         and (expires_at is null or expires_at > now())) then
    return 'KYC_REQUIRED';
  end if;
  if exists (select 1 from public.risk_holds h
      where h.subject_type = 'user' and h.subject_id = p_user and h.released_at is null
        and (h.expires_at is null or h.expires_at > now())
        and h.scope in (p_action, 'all')) then
    return 'RESTRICTED_BY_HOLD';
  end if;
  return null;
end $$;

-- ---------- campaigns / tasks ----------
create or replace function public.campaign_available_minor(p_campaign uuid, p_currency char) returns bigint
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select b.balance_minor from public.ledger_accounts a
                     join public.ledger_balances b on b.account_id = a.id
                    where a.code = 'CAMPAIGN_FUNDS' and a.campaign_id = p_campaign and a.currency = p_currency), 0)
       - coalesce((select sum(amount_minor) from public.campaign_budget_reservations
                    where campaign_id = p_campaign and state = 'reserved' and currency = p_currency), 0)
$$;

create or replace function public.assign_task(p_user uuid, p_campaign uuid, p_idem text, p_request_id text,
  p_hourly_limit int default 20) returns public.task_assignments
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_ex public.task_assignments; c public.campaigns; v public.campaign_versions; p public.profiles;
  adv public.advertisers; v_gate text; v_acct uuid; v_bal bigint; v_reserved bigint; v_count int;
  v_res uuid := gen_random_uuid(); v_asg uuid := gen_random_uuid(); v_exp timestamptz; r public.task_assignments;
begin
  select * into v_ex from public.task_assignments where user_id = p_user and idempotency_key = p_idem;
  if found then return v_ex; end if;

  select * into c from public.campaigns where id = p_campaign;
  if not found or c.state <> 'active' or c.current_version_id is null
     or (c.starts_at is not null and c.starts_at > now()) or (c.ends_at is not null and c.ends_at <= now()) then
    raise exception 'CAMPAIGN_NOT_AVAILABLE';
  end if;
  select * into v from public.campaign_versions where id = c.current_version_id;
  if v.moderation_status <> 'approved' or v.valid_from > now() or (v.valid_to is not null and v.valid_to <= now()) then
    raise exception 'CAMPAIGN_NOT_AVAILABLE';
  end if;
  select * into adv from public.advertisers where id = c.advertiser_id;
  if adv.status <> 'approved' then raise exception 'ADVERTISER_NOT_APPROVED'; end if;
  if exists (select 1 from public.risk_holds h where h.released_at is null
       and (h.expires_at is null or h.expires_at > now())
       and ((h.subject_type = 'campaign' and h.subject_id = c.id) or (h.subject_type = 'advertiser' and h.subject_id = adv.id))
       and h.scope in ('tasks','all')) then
    raise exception 'CAMPAIGN_NOT_AVAILABLE';
  end if;

  v_gate := public.user_gate_check(p_user, 'tasks');
  if v_gate is not null then raise exception '%', v_gate; end if;
  select * into p from public.profiles where user_id = p_user;
  if p.country_code <> v.country_code then raise exception 'COUNTRY_MISMATCH'; end if;
  if not public.market_capability(v.country_code, 'tasks') then raise exception 'MARKET_TASKS_DISABLED'; end if;

  if exists (select 1 from public.task_assignments where user_id = p_user and version_id = v.id
              and status in ('assigned','submitted','settled')) then
    raise exception 'TASK_ALREADY_ASSIGNED';
  end if;
  select count(*) into v_count from public.task_assignments
    where user_id = p_user and assigned_at > now() - interval '1 hour';
  if v_count >= p_hourly_limit then raise exception 'RATE_LIMITED'; end if;

  -- Serialise on the campaign funds account: concurrent claims cannot overspend (AC-05)
  v_acct := public.ledger_account('CAMPAIGN_FUNDS', v.reward_currency, 'advertiser', c.advertiser_id, c.id);
  v_bal := public.ledger_lock(v_acct);
  select coalesce(sum(amount_minor), 0) into v_reserved from public.campaign_budget_reservations
    where campaign_id = c.id and state = 'reserved' and currency = v.reward_currency;
  if v_bal - v_reserved < v.advertiser_charge_minor then raise exception 'BUDGET_EXHAUSTED'; end if;
  select count(*) into v_count from public.campaign_budget_reservations
    where version_id = v.id and state in ('reserved','consumed');
  if v_count >= v.max_outcomes then raise exception 'CAMPAIGN_CAP_REACHED'; end if;

  v_exp := now() + make_interval(mins => v.time_limit_minutes);
  insert into public.campaign_budget_reservations (id, campaign_id, version_id, amount_minor, currency, expires_at, source_event_key)
  values (v_res, c.id, v.id, v.advertiser_charge_minor, v.reward_currency, v_exp, 'assign:' || p_user || ':' || p_idem);
  insert into public.task_assignments (id, user_id, campaign_id, version_id, country_code, reservation_id, expires_at,
      reward_amount_minor, reward_currency, points_awarded, points_rule_version, idempotency_key, terms_snapshot)
  values (v_asg, p_user, c.id, v.id, v.country_code, v_res, v_exp,
      v.reward_amount_minor, v.reward_currency, v.points_awarded, v.points_rule_version, p_idem,
      jsonb_build_object('campaign_version', v.version, 'task_type', v.task_type, 'title', v.title,
        'instructions', v.instructions, 'criteria_hash', md5(v.criteria_json::text),
        'verification_rule_version', v.verification_rule_version, 'terms_version', v.terms_version,
        'privacy_notice_version', v.privacy_notice_version, 'time_limit_minutes', v.time_limit_minutes,
        'reward', jsonb_build_object('amount_minor', v.reward_amount_minor, 'currency', v.reward_currency)))
  returning * into r;
  update public.campaign_budget_reservations set assignment_id = v_asg where id = v_res;
  return r;
end $$;

create or replace function public.submit_task(p_user uuid, p_assignment uuid, p_evidence jsonb, p_hash text,
  p_client_build text, p_request_id text) returns public.task_submissions
language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.task_assignments; s public.task_submissions; v_status text;
begin
  select * into a from public.task_assignments where id = p_assignment for update;
  if not found or a.user_id <> p_user then raise exception 'NOT_FOUND'; end if;
  select * into s from public.task_submissions where assignment_id = a.id;
  if found then
    if s.evidence_hash = p_hash then return s; end if;
    raise exception 'SUBMISSION_EXISTS';
  end if;
  if a.status <> 'assigned' then raise exception 'ASSIGNMENT_NOT_OPEN'; end if;
  if a.expires_at <= now() then raise exception 'ASSIGNMENT_EXPIRED'; end if;   -- server time only
  v_status := public.user_gate_check(p_user, 'reward');
  if v_status is not null and v_status <> 'MARKET_REWARD_POSTING_DISABLED' then raise exception '%', v_status; end if;
  insert into public.task_submissions (assignment_id, user_id, evidence_refs, evidence_hash, client_build, status)
  values (a.id, p_user, coalesce(p_evidence, '{}'::jsonb), p_hash, p_client_build, 'verification_pending')
  returning * into s;
  update public.task_assignments set status = 'submitted', submitted_at = now() where id = a.id;
  perform public.outbox_enqueue('task.verify_requested', 'task_submission', s.id,
      jsonb_build_object('submission_id', s.id), 'verify:' || s.id);
  return s;
end $$;

-- Single trusted decision function. Idempotent: at most one award per assignment (AC-06/07).
create or replace function public.decide_submission(p_submission uuid, p_decision text, p_verifier_code text,
  p_verifier_ref text, p_reason text, p_rule_version text, p_actor_type text, p_actor uuid, p_request_id text)
returns public.task_submissions
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  s public.task_submissions; a public.task_assignments; r public.campaign_budget_reservations;
  v_funds uuid; v_payable uuid; v_fee uuid; v_fee_amt bigint; v_j uuid; v_gate text; v_lines jsonb;
begin
  if p_decision not in ('verified','rejected','needs_review') then raise exception 'INVALID_DECISION'; end if;
  select * into s from public.task_submissions where id = p_submission for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if s.status in ('verified','rejected') then
    if s.status = p_decision then return s; end if;
    raise exception 'DECISION_CONFLICT';
  end if;
  select * into a from public.task_assignments where id = s.assignment_id for update;
  select * into r from public.campaign_budget_reservations where id = a.reservation_id for update;

  if p_decision = 'needs_review' then
    update public.task_submissions set status = 'needs_review', reason_code = p_reason, verifier_code = p_verifier_code,
      verifier_ref = p_verifier_ref, verification_rule_version = p_rule_version where id = s.id returning * into s;
    return s;
  end if;

  if p_decision = 'rejected' then
    update public.campaign_budget_reservations set state = 'released', released_at = now()
      where id = r.id and state = 'reserved';
    update public.task_assignments set status = 'rejected', verified_at = now() where id = a.id;
    update public.task_submissions set status = 'rejected', reason_code = p_reason, verifier_code = p_verifier_code,
      verifier_ref = p_verifier_ref, verification_rule_version = p_rule_version, decided_at = now(),
      reviewer_id = case when p_actor_type = 'staff' then p_actor end where id = s.id returning * into s;
    perform public.outbox_enqueue('notification.send', 'task_assignment', a.id,
      jsonb_build_object('user_id', a.user_id, 'template', 'task_rejected', 'resource_type', 'task_assignment', 'resource_id', a.id),
      'notify:task_rejected:' || a.id);
    return s;
  end if;

  -- verified path
  if r.state <> 'reserved' then raise exception 'RESERVATION_NOT_OPEN'; end if;
  v_gate := public.user_gate_check(a.user_id, 'reward');
  if v_gate is not null then
    update public.task_submissions set status = 'needs_review', reason_code = v_gate where id = s.id returning * into s;
    return s;                                         -- keep reservation; retry once the gate clears
  end if;
  v_fee_amt := r.amount_minor - a.reward_amount_minor;
  v_funds   := public.ledger_account('CAMPAIGN_FUNDS', a.reward_currency, 'advertiser',
                 (select advertiser_id from public.campaigns where id = a.campaign_id), a.campaign_id);
  v_payable := public.ledger_account('PARTICIPANT_REWARD_PAYABLE', a.reward_currency, 'user', a.user_id);
  v_lines := jsonb_build_array(
    jsonb_build_object('account_id', v_funds, 'debit', r.amount_minor, 'credit', 0),
    jsonb_build_object('account_id', v_payable, 'debit', 0, 'credit', a.reward_amount_minor));
  if v_fee_amt > 0 then
    v_fee := public.ledger_account('PLATFORM_FEE_REVENUE', a.reward_currency);
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('account_id', v_fee, 'debit', 0, 'credit', v_fee_amt));
  end if;
  if a.reward_amount_minor = 0 then
    -- zero-value reward: nothing to post to participant; still consume reservation
    v_lines := jsonb_build_array(
      jsonb_build_object('account_id', v_funds, 'debit', r.amount_minor, 'credit', 0),
      jsonb_build_object('account_id', public.ledger_account('PLATFORM_FEE_REVENUE', a.reward_currency), 'debit', 0, 'credit', r.amount_minor));
  end if;
  v_j := public.post_journal('reward_award', a.id::text, 'award:' || a.id, a.reward_currency, v_lines,
           p_actor_type, p_actor, 'TASK_VERIFIED', p_request_id);
  insert into public.reward_awards (assignment_id, user_id, campaign_id, amount_minor, currency, points_awarded,
      points_rule_version, ledger_journal_id, source_event_id)
  values (a.id, a.user_id, a.campaign_id, a.reward_amount_minor, a.reward_currency, a.points_awarded,
      a.points_rule_version, v_j, 'award:' || a.id);
  update public.campaign_budget_reservations set state = 'consumed', consumed_at = now() where id = r.id;
  update public.task_assignments set status = 'settled', verified_at = now() where id = a.id;
  update public.task_submissions set status = 'verified', reason_code = p_reason, verifier_code = p_verifier_code,
      verifier_ref = p_verifier_ref, verification_rule_version = p_rule_version, decided_at = now(),
      reviewer_id = case when p_actor_type = 'staff' then p_actor end where id = s.id returning * into s;
  perform public.outbox_enqueue('notification.send', 'task_assignment', a.id,
      jsonb_build_object('user_id', a.user_id, 'template', 'reward_posted', 'resource_type', 'reward_award', 'resource_id', a.id),
      'notify:reward_posted:' || a.id);
  return s;
end $$;

create or replace function public.expire_stale_assignments(p_limit int default 500) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare n int := 0; a record;
begin
  for a in select id, reservation_id from public.task_assignments
           where status = 'assigned' and expires_at <= now() order by expires_at
           for update skip locked limit p_limit loop
    update public.task_assignments set status = 'expired' where id = a.id;
    update public.campaign_budget_reservations set state = 'released', released_at = now()
      where id = a.reservation_id and state = 'reserved';
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------- campaign funding / refunds ----------
create or replace function public.create_funding_intent(p_campaign uuid, p_provider text, p_amount bigint,
  p_currency char, p_intent_ref text, p_idem text, p_actor uuid) returns public.campaign_funding_events
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.campaigns; adv public.advertisers; e public.campaign_funding_events;
begin
  select * into e from public.campaign_funding_events where idempotency_key = p_idem;
  if found then return e; end if;
  select * into c from public.campaigns where id = p_campaign;
  if not found then raise exception 'NOT_FOUND'; end if;
  select * into adv from public.advertisers where id = c.advertiser_id;
  if adv.status <> 'approved' then raise exception 'ADVERTISER_NOT_APPROVED'; end if;
  if not public.market_capability(c.country_code, 'funding') then raise exception 'MARKET_FUNDING_DISABLED'; end if;
  if p_currency <> coalesce((public.market_current(c.country_code)).payout_currency, p_currency)
     and not public.market_capability(c.country_code, 'fx') then
    raise exception 'FX_NOT_ENABLED';
  end if;
  insert into public.campaign_funding_events (campaign_id, advertiser_id, provider_code, provider_intent_ref,
      amount_minor, currency, idempotency_key, requested_by)
  values (c.id, c.advertiser_id, p_provider, p_intent_ref, p_amount, p_currency, p_idem, p_actor)
  returning * into e;
  return e;
end $$;

-- Funds become campaign-available ONLY here, after a trusted settlement event (5.5).
create or replace function public.settle_campaign_funding(p_provider text, p_intent_ref text, p_txn_ref text,
  p_amount bigint, p_currency char, p_fee bigint, p_event_hash text, p_settled_at timestamptz,
  p_fx_trade uuid, p_request_id text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare e public.campaign_funding_events; v_cash uuid; v_funds uuid; v_susp uuid; v_j uuid;
begin
  select * into e from public.campaign_funding_events
    where provider_code = p_provider and provider_intent_ref = p_intent_ref and kind = 'funding' for update;
  if found and e.status = 'settled' then
    if e.provider_txn_ref = p_txn_ref then return 'already_settled'; end if;
    raise exception 'FUNDING_CONFLICT';
  end if;
  v_cash := public.ledger_account('CASH_CLEARING', p_currency, 'provider', null, null, p_provider);
  if not found or e.amount_minor <> p_amount or e.currency <> p_currency then
    -- cannot match: park in suspense, restricted from spend until resolved
    v_susp := public.ledger_account('SUSPENSE', p_currency);
    perform public.post_journal('unapplied_cash', coalesce(p_txn_ref, p_intent_ref), 'unapplied:' || p_provider || ':' || p_txn_ref,
      p_currency, jsonb_build_array(
        jsonb_build_object('account_id', v_cash, 'debit', p_amount, 'credit', 0),
        jsonb_build_object('account_id', v_susp, 'debit', 0, 'credit', p_amount)),
      'provider', null, 'UNAPPLIED_CASH', p_request_id);
    return 'suspense';
  end if;
  v_funds := public.ledger_account('CAMPAIGN_FUNDS', p_currency, 'advertiser', e.advertiser_id, e.campaign_id);
  v_j := public.post_journal('campaign_funding', e.id::text, 'funding:' || e.id, p_currency, jsonb_build_array(
      jsonb_build_object('account_id', v_cash, 'debit', p_amount, 'credit', 0),
      jsonb_build_object('account_id', v_funds, 'debit', 0, 'credit', p_amount)),
    'provider', null, 'FUNDING_SETTLED', p_request_id, null, p_fx_trade);
  update public.campaign_funding_events set status = 'settled', provider_txn_ref = p_txn_ref, fee_minor = coalesce(p_fee, 0),
      settled_at = coalesce(p_settled_at, now()), raw_event_hash = p_event_hash, fx_trade_id = p_fx_trade, journal_id = v_j
    where id = e.id;
  return 'settled';
end $$;

-- Refund of UNUSED settled funds: needs maker + distinct checker, no open reservations.
create or replace function public.request_campaign_refund(p_campaign uuid, p_amount bigint, p_currency char,
  p_provider text, p_idem text, p_actor uuid) returns public.campaign_funding_events
language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.campaigns; e public.campaign_funding_events;
begin
  select * into e from public.campaign_funding_events where idempotency_key = p_idem;
  if found then return e; end if;
  select * into c from public.campaigns where id = p_campaign;
  if not found then raise exception 'NOT_FOUND'; end if;
  insert into public.campaign_funding_events (campaign_id, advertiser_id, kind, provider_code, amount_minor, currency,
      idempotency_key, requested_by)
  values (c.id, c.advertiser_id, 'refund', p_provider, p_amount, p_currency, p_idem, p_actor) returning * into e;
  return e;
end $$;

create or replace function public.approve_campaign_refund(p_event uuid, p_approver uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare e public.campaign_funding_events;
begin
  select * into e from public.campaign_funding_events where id = p_event and kind = 'refund' for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if e.requested_by = p_approver then raise exception 'DUAL_CONTROL_REQUIRED'; end if;
  update public.campaign_funding_events set approved_by = p_approver where id = p_event;
end $$;

create or replace function public.settle_campaign_refund(p_event uuid, p_txn_ref text, p_request_id text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare e public.campaign_funding_events; v_funds uuid; v_cash uuid; v_j uuid; v_avail bigint;
begin
  select * into e from public.campaign_funding_events where id = p_event and kind = 'refund' for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if e.status = 'settled' then return 'already_settled'; end if;
  if e.approved_by is null then raise exception 'APPROVAL_REQUIRED'; end if;
  v_funds := public.ledger_account('CAMPAIGN_FUNDS', e.currency, 'advertiser', e.advertiser_id, e.campaign_id);
  perform public.ledger_lock(v_funds);
  if exists (select 1 from public.campaign_budget_reservations where campaign_id = e.campaign_id and state = 'reserved') then
    raise exception 'RESERVATIONS_OPEN';
  end if;
  v_avail := public.ledger_balance(v_funds);
  if v_avail < e.amount_minor then raise exception 'INSUFFICIENT_CAMPAIGN_FUNDS'; end if;
  v_cash := public.ledger_account('CASH_CLEARING', e.currency, 'provider', null, null, e.provider_code);
  v_j := public.post_journal('campaign_refund', e.id::text, 'refund:' || e.id, e.currency, jsonb_build_array(
      jsonb_build_object('account_id', v_funds, 'debit', e.amount_minor, 'credit', 0),
      jsonb_build_object('account_id', v_cash, 'debit', 0, 'credit', e.amount_minor)),
    'provider', null, 'CAMPAIGN_REFUND', p_request_id);
  update public.campaign_funding_events set status = 'settled', provider_txn_ref = p_txn_ref, settled_at = now(), journal_id = v_j
    where id = e.id;
  return 'settled';
end $$;
