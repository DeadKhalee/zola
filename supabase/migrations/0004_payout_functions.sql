-- =====================================================================
-- 0004_payout_functions.sql : payouts, memberships, reconciliation,
-- manual adjustments, FX trade recording
-- =====================================================================

-- ---------- payouts (5.4, 9.3) ----------
create or replace function public.create_payout_quote(p_user uuid, p_destination uuid, p_amount bigint,
  p_idem text, p_request_id text) returns public.payout_quotes
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.payout_quotes; p public.profiles; d public.payout_destinations; m public.country_market_controls;
  cfg public.provider_configs; v_gate text; v_acct uuid; v_avail bigint; v_fee bigint; v_open bigint;
begin
  select * into q from public.payout_quotes where user_id = p_user and idempotency_key = p_idem;
  if found then return q; end if;
  v_gate := public.user_gate_check(p_user, 'payout');
  if v_gate is not null then raise exception '%', v_gate; end if;
  select * into p from public.profiles where user_id = p_user;
  m := public.market_current(p.country_code);
  select * into cfg from public.provider_configs where id = m.provider_config_id and status = 'active';
  if not found then raise exception 'MARKET_PAYOUT_DISABLED'; end if;
  select * into d from public.payout_destinations where id = p_destination and user_id = p_user;
  if not found or d.status <> 'active' then raise exception 'DESTINATION_INVALID'; end if;
  if d.verification_state <> 'verified' or d.provider_code <> cfg.provider_code or d.country_code <> p.country_code then
    raise exception 'DESTINATION_NOT_VERIFIED';
  end if;
  if p_amount < cfg.payout_min_minor then raise exception 'BELOW_PAYOUT_MINIMUM'; end if;
  v_acct := public.ledger_account('PARTICIPANT_REWARD_PAYABLE', cfg.currency, 'user', p_user);
  v_avail := public.ledger_balance(v_acct);
  if p_amount > v_avail then raise exception 'INSUFFICIENT_BALANCE'; end if;
  v_fee := cfg.payout_fee_flat_minor + ((p_amount * cfg.payout_fee_bps) + 9999) / 10000;   -- ceil
  if p_amount - v_fee <= 0 then raise exception 'FEE_EXCEEDS_AMOUNT'; end if;
  insert into public.payout_quotes (user_id, destination_id, market_code, provider_code, provider_config_id,
      amount_minor, fee_minor, net_amount_minor, currency, timing_text, disclosure_version, idempotency_key, expires_at)
  values (p_user, d.id, p.country_code, cfg.provider_code, cfg.id, p_amount, v_fee, p_amount - v_fee, cfg.currency,
      cfg.payout_timing_text, cfg.disclosure_version, p_idem, now() + interval '10 minutes')
  returning * into q;
  return q;
end $$;

create or replace function public.payout_log(p_payout uuid, p_from text, p_to text, p_actor_type text, p_actor uuid, p_reason text)
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.payout_state_history (payout_id, from_state, to_state, actor_type, actor_id, reason)
  values (p_payout, p_from, p_to, p_actor_type, p_actor, p_reason) $$;

-- Confirm a quote: consume once, reserve gross from available -> in-flight, enqueue screening.
create or replace function public.request_payout(p_user uuid, p_quote uuid, p_idem text, p_request_id text)
returns public.payout_requests
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  pr public.payout_requests; q public.payout_quotes; v_gate text; v_pay uuid; v_flight uuid; v_acct uuid;
  v_id uuid := gen_random_uuid(); v_j uuid; v_bal bigint;
begin
  select * into pr from public.payout_requests where idempotency_key = p_idem and user_id = p_user;
  if found then return pr; end if;
  select * into q from public.payout_quotes where id = p_quote and user_id = p_user for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if q.consumed_at is not null then raise exception 'QUOTE_CONSUMED'; end if;
  if q.expires_at <= now() then raise exception 'QUOTE_EXPIRED'; end if;
  v_gate := public.user_gate_check(p_user, 'payout');
  if v_gate is not null then raise exception '%', v_gate; end if;
  if exists (select 1 from public.payout_destinations where id = q.destination_id and (status <> 'active' or verification_state <> 'verified')) then
    raise exception 'DESTINATION_NOT_VERIFIED';
  end if;
  v_pay := public.ledger_account('PARTICIPANT_REWARD_PAYABLE', q.currency, 'user', p_user);
  v_flight := public.ledger_account('PAYOUT_IN_FLIGHT', q.currency, 'user', p_user);
  v_bal := public.ledger_lock(v_pay);
  if v_bal < q.amount_minor then raise exception 'INSUFFICIENT_BALANCE'; end if;
  v_j := public.post_journal('payout_reserve', v_id::text, 'payout_reserve:' || v_id, q.currency, jsonb_build_array(
      jsonb_build_object('account_id', v_pay, 'debit', q.amount_minor, 'credit', 0),
      jsonb_build_object('account_id', v_flight, 'debit', 0, 'credit', q.amount_minor)),
    'user', p_user, 'PAYOUT_REQUESTED', p_request_id);
  insert into public.payout_requests (id, user_id, destination_id, market_code, provider_code, amount_minor, currency,
      fee_minor, net_amount_minor, quote_id, disclosure_version, idempotency_key, journal_id, accepted_at)
  values (v_id, p_user, q.destination_id, q.market_code, q.provider_code, q.amount_minor, q.currency,
      q.fee_minor, q.net_amount_minor, q.id, q.disclosure_version, p_idem, v_j, now())
  returning * into pr;
  update public.payout_quotes set consumed_at = now() where id = q.id;
  perform public.payout_log(pr.id, null, 'requested', 'user', p_user, 'user_confirmed_quote');
  perform public.outbox_enqueue('payout.screen', 'payout_request', pr.id, jsonb_build_object('payout_id', pr.id), 'payout_screen:' || pr.id);
  return pr;
end $$;

create or replace function public.payout_transition(p_payout uuid, p_to text, p_actor_type text, p_actor uuid, p_reason text)
returns public.payout_requests language plpgsql security definer set search_path = public, pg_temp as $$
declare pr public.payout_requests;
begin
  select * into pr from public.payout_requests where id = p_payout for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if pr.state = p_to then return pr; end if;                -- idempotent
  update public.payout_requests set state = p_to,
      paid_at = case when p_to = 'paid' then now() else paid_at end,
      failed_at = case when p_to in ('failed','returned') then now() else failed_at end
    where id = p_payout returning * into pr;
  perform public.payout_log(p_payout, null, p_to, p_actor_type, p_actor, p_reason);
  return pr;
end $$;

-- User/ops cancellation before provider acceptance: reverse reservation.
create or replace function public.payout_cancel(p_payout uuid, p_actor_type text, p_actor uuid, p_reason text, p_request_id text)
returns public.payout_requests language plpgsql security definer set search_path = public, pg_temp as $$
declare pr public.payout_requests; v_j uuid;
begin
  select * into pr from public.payout_requests where id = p_payout for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if pr.state = 'cancelled' then return pr; end if;
  if pr.state not in ('requested','screening','queued') then raise exception 'INVALID_PAYOUT_TRANSITION'; end if;
  v_j := public.reverse_journal(pr.journal_id, 'payout_cancel:' || pr.id, p_actor_type, p_actor, 'PAYOUT_CANCELLED', p_request_id);
  update public.payout_requests set state = 'cancelled' where id = pr.id returning * into pr;
  perform public.payout_log(pr.id, null, 'cancelled', p_actor_type, p_actor, p_reason);
  return pr;
end $$;

-- Definitive failure/return: reverse the in-flight reservation (never edit/delete).
create or replace function public.payout_fail(p_payout uuid, p_failure_code text, p_returned boolean,
  p_actor_type text, p_actor uuid, p_request_id text) returns public.payout_requests
language plpgsql security definer set search_path = public, pg_temp as $$
declare pr public.payout_requests; v_flight uuid; v_pay uuid; v_cash uuid; v_to text := case when p_returned then 'returned' else 'failed' end;
begin
  select * into pr from public.payout_requests where id = p_payout for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if pr.state in ('failed','returned') then return pr; end if;
  v_flight := public.ledger_account('PAYOUT_IN_FLIGHT', pr.currency, 'user', pr.user_id);
  v_pay := public.ledger_account('PARTICIPANT_REWARD_PAYABLE', pr.currency, 'user', pr.user_id);
  if pr.settlement_journal_id is null then
    perform public.post_journal('payout_failed', pr.id::text, 'payout_fail:' || pr.id, pr.currency, jsonb_build_array(
        jsonb_build_object('account_id', v_flight, 'debit', pr.amount_minor, 'credit', 0),
        jsonb_build_object('account_id', v_pay, 'debit', 0, 'credit', pr.amount_minor)),
      p_actor_type, p_actor, 'PAYOUT_' || upper(v_to), p_request_id, pr.journal_id);
  else
    -- already settled in ledger then returned by the provider: cash comes back
    v_cash := public.ledger_account('CASH_CLEARING', pr.currency, 'provider', null, null, pr.provider_code);
    perform public.post_journal('payout_returned', pr.id::text, 'payout_fail:' || pr.id, pr.currency, jsonb_build_array(
        jsonb_build_object('account_id', v_cash, 'debit', pr.amount_minor, 'credit', 0),
        jsonb_build_object('account_id', v_pay, 'debit', 0, 'credit', pr.amount_minor)),
      p_actor_type, p_actor, 'PAYOUT_RETURNED', p_request_id, pr.settlement_journal_id);
  end if;
  update public.payout_requests set state = v_to, failure_code_safe = p_failure_code where id = pr.id returning * into pr;
  perform public.payout_log(pr.id, null, v_to, p_actor_type, p_actor, p_failure_code);
  perform public.outbox_enqueue('notification.send', 'payout_request', pr.id,
      jsonb_build_object('user_id', pr.user_id, 'template', 'payout_' || v_to, 'resource_type', 'payout_request', 'resource_id', pr.id),
      'notify:payout_' || v_to || ':' || pr.id);
  return pr;
end $$;

-- Ledger settlement of a paid payout (needs provider evidence / reconciliation match).
create or replace function public.payout_settle_ledger(p_payout uuid, p_evidence text, p_actor_type text, p_actor uuid,
  p_request_id text) returns public.payout_requests
language plpgsql security definer set search_path = public, pg_temp as $$
declare pr public.payout_requests; v_flight uuid; v_cash uuid; v_j uuid;
begin
  select * into pr from public.payout_requests where id = p_payout for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if pr.settlement_journal_id is not null then return pr; end if;
  if pr.state <> 'paid' then raise exception 'PAYOUT_NOT_PAID'; end if;
  if p_evidence is null or length(p_evidence) = 0 then raise exception 'EVIDENCE_REQUIRED'; end if;
  v_flight := public.ledger_account('PAYOUT_IN_FLIGHT', pr.currency, 'user', pr.user_id);
  v_cash := public.ledger_account('CASH_CLEARING', pr.currency, 'provider', null, null, pr.provider_code);
  v_j := public.post_journal('payout_settled', pr.id::text, 'payout_settle:' || pr.id, pr.currency, jsonb_build_array(
      jsonb_build_object('account_id', v_flight, 'debit', pr.amount_minor, 'credit', 0),
      jsonb_build_object('account_id', v_cash, 'debit', 0, 'credit', pr.amount_minor)),
    p_actor_type, p_actor, 'PAYOUT_SETTLED', p_request_id);
  update public.payout_requests set settlement_journal_id = v_j, settled_at = now() where id = pr.id returning * into pr;
  return pr;
end $$;

-- ---------- memberships (never touches reward / campaign accounts) ----------
create or replace function public.create_membership_checkout(p_user uuid, p_product uuid, p_provider text,
  p_idem text) returns public.membership_payments
language plpgsql security definer set search_path = public, pg_temp as $$
declare pay public.membership_payments; prod public.membership_products; m uuid := gen_random_uuid(); v_gate text; pf public.profiles;
begin
  select * into pay from public.membership_payments where idempotency_key = p_idem;
  if found then return pay; end if;
  v_gate := public.user_gate_check(p_user, 'membership');
  if v_gate is not null then raise exception '%', v_gate; end if;
  select * into pf from public.profiles where user_id = p_user;
  select * into prod from public.membership_products where id = p_product and published_at is not null
     and active_from <= now() and (active_to is null or active_to > now());
  if not found or prod.country_code <> pf.country_code then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;
  insert into public.memberships (id, user_id, product_id, provider_code, state, auto_renew)
  values (m, p_user, prod.id, p_provider, 'pending', prod.billing_period <> 'one_time');
  insert into public.membership_payments (membership_id, provider_code, amount_minor, currency, idempotency_key)
  values (m, p_provider, prod.price_minor, prod.currency, p_idem) returning * into pay;
  return pay;
end $$;

create or replace function public.settle_membership_payment(p_provider text, p_provider_ref text, p_payment uuid,
  p_amount bigint, p_currency char, p_tax bigint, p_fee bigint, p_request_id text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare pay public.membership_payments; m public.memberships; prod public.membership_products;
  v_cash uuid; v_def uuid; v_tax uuid; v_j uuid; v_lines jsonb;
begin
  select * into pay from public.membership_payments where id = p_payment for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if pay.state = 'settled' then return 'already_settled'; end if;
  if pay.amount_minor <> p_amount or pay.currency <> p_currency then raise exception 'AMOUNT_MISMATCH'; end if;
  select * into m from public.memberships where id = pay.membership_id for update;
  select * into prod from public.membership_products where id = m.product_id;
  v_cash := public.ledger_account('CASH_CLEARING', pay.currency, 'provider', null, null, p_provider);
  v_def := public.ledger_account('MEMBERSHIP_DEFERRED_REVENUE', pay.currency);
  v_lines := jsonb_build_array(jsonb_build_object('account_id', v_cash, 'debit', pay.amount_minor, 'credit', 0));
  if coalesce(p_tax, 0) > 0 then
    v_tax := public.ledger_account('TAX_PAYABLE', pay.currency);
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object('account_id', v_def, 'debit', 0, 'credit', pay.amount_minor - p_tax),
      jsonb_build_object('account_id', v_tax, 'debit', 0, 'credit', p_tax));
  else
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('account_id', v_def, 'debit', 0, 'credit', pay.amount_minor));
  end if;
  v_j := public.post_journal('membership_payment', pay.id::text, 'membership_pay:' || pay.id, pay.currency, v_lines,
           'provider', null, 'MEMBERSHIP_PAID', p_request_id);
  update public.membership_payments set state = 'settled', provider_ref = p_provider_ref, paid_at = now(),
      tax_minor = coalesce(p_tax, 0), fee_minor = coalesce(p_fee, 0), ledger_journal_id = v_j where id = pay.id;
  update public.memberships set state = 'active', starts_at = now(), ends_at = now() + make_interval(days => prod.term_days),
      purchase_journal_id = v_j where id = m.id;
  return 'settled';
end $$;

create or replace function public.cancel_membership(p_user uuid, p_membership uuid, p_reason text) returns public.memberships
language plpgsql security definer set search_path = public, pg_temp as $$
declare m public.memberships;
begin
  update public.memberships set auto_renew = false, state = case when state = 'pending' then 'cancelled' else state end,
      cancelled_at = now(), cancellation_reason = p_reason
    where id = p_membership and user_id = p_user returning * into m;
  if not found then raise exception 'NOT_FOUND'; end if;
  return m;           -- earned rewards / task eligibility / payout rights are untouched (AC-09)
end $$;

-- Straight-line recognition of deferred revenue (idempotent per payment/day).
create or replace function public.recognize_membership_revenue(p_as_of timestamptz default now()) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare r record; v_net bigint; v_target bigint; v_delta bigint; n int := 0; v_def uuid; v_rev uuid; v_frac numeric;
begin
  for r in select pay.*, m.starts_at, m.ends_at from public.membership_payments pay
             join public.memberships m on m.id = pay.membership_id
            where pay.state = 'settled' and m.starts_at is not null and pay.recognized_minor < pay.amount_minor - pay.tax_minor
            for update of pay skip locked loop
    v_net := r.amount_minor - r.tax_minor;
    v_frac := least(1, greatest(0, extract(epoch from (p_as_of - r.starts_at)) / nullif(extract(epoch from (r.ends_at - r.starts_at)), 0)));
    v_target := floor(v_net * v_frac);
    v_delta := v_target - r.recognized_minor;
    if v_delta > 0 then
      v_def := public.ledger_account('MEMBERSHIP_DEFERRED_REVENUE', r.currency);
      v_rev := public.ledger_account('MEMBERSHIP_REVENUE', r.currency);
      perform public.post_journal('membership_revenue', r.id::text, 'memrev:' || r.id || ':' || to_char(p_as_of, 'YYYYMMDD'), r.currency,
        jsonb_build_array(jsonb_build_object('account_id', v_def, 'debit', v_delta, 'credit', 0),
                          jsonb_build_object('account_id', v_rev, 'debit', 0, 'credit', v_delta)),
        'system', null, 'MEMBERSHIP_EARNED', null);
      update public.membership_payments set recognized_minor = recognized_minor + v_delta where id = r.id;
      n := n + 1;
    end if;
  end loop;
  update public.memberships set state = 'expired' where state = 'active' and ends_at <= p_as_of and not auto_renew;
  return n;
end $$;

-- ---------- FX (provider-executed trades only) ----------
create or replace function public.record_fx_trade(p_provider text, p_trade_ref text, p_quote_ref text,
  p_src_amt bigint, p_src_cur char, p_tgt_amt bigint, p_tgt_cur char, p_rate numeric, p_fee bigint, p_fee_cur char,
  p_executed_at timestamptz, p_direction text, p_evidence text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if p_evidence is null or length(p_evidence) = 0 then raise exception 'EVIDENCE_REQUIRED'; end if;
  insert into public.fx_trades (provider_code, provider_trade_ref, quote_ref, source_amount_minor, source_currency,
      target_amount_minor, target_currency, actual_rate_numeric, fee_minor, fee_currency, executed_at, direction, evidence_ref)
  values (p_provider, p_trade_ref, p_quote_ref, p_src_amt, p_src_cur, p_tgt_amt, p_tgt_cur, p_rate, coalesce(p_fee, 0),
      p_fee_cur, p_executed_at, p_direction, p_evidence)
  on conflict (provider_trade_ref) do nothing returning id into v_id;
  if v_id is null then select id into v_id from public.fx_trades where provider_trade_ref = p_trade_ref; end if;
  return v_id;
end $$;

-- ---------- manual adjustments (maker-checker, 5.3) ----------
create or replace function public.adjustment_propose(p_currency char, p_lines jsonb, p_reason_code text, p_reason text,
  p_evidence text, p_exception uuid, p_actor uuid) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid; v_d bigint; v_c bigint;
begin
  select coalesce(sum((e->>'debit')::bigint), 0), coalesce(sum((e->>'credit')::bigint), 0) into v_d, v_c
    from jsonb_array_elements(p_lines) e;
  if v_d <> v_c or v_d = 0 then raise exception 'LEDGER_UNBALANCED'; end if;
  if p_evidence is null or length(trim(p_evidence)) = 0 then raise exception 'EVIDENCE_REQUIRED'; end if;
  insert into public.manual_adjustments (currency, lines, reason_code, reason_text, evidence_ref, related_exception_id, proposed_by)
  values (p_currency, p_lines, p_reason_code, p_reason, p_evidence, p_exception, p_actor) returning id into v_id;
  return v_id;
end $$;

create or replace function public.adjustment_approve(p_id uuid, p_approver uuid, p_request_id text) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare a public.manual_adjustments; v_j uuid;
begin
  select * into a from public.manual_adjustments where id = p_id for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if a.state = 'approved' then return a.journal_id; end if;
  if a.state <> 'proposed' then raise exception 'REQUEST_NOT_PENDING'; end if;
  if a.proposed_by = p_approver then raise exception 'DUAL_CONTROL_REQUIRED'; end if;
  v_j := public.post_journal('manual_adjustment', a.id::text, 'adj:' || a.id, a.currency, a.lines,
          'staff', p_approver, a.reason_code, p_request_id);
  update public.manual_adjustments set state = 'approved', approved_by = p_approver, journal_id = v_j, decided_at = now() where id = a.id;
  if a.related_exception_id is not null then
    update public.reconciliation_items set resolution_ref = 'adj:' || a.id, resolved_at = now(), approved_by = p_approver
      where id = a.related_exception_id;
  end if;
  return v_j;
end $$;

-- ---------- reconciliation (5.5, 9.5) ----------
create or replace function public.recon_match_run(p_run uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare run public.reconciliation_runs; it record; v_id uuid; v_amt bigint; v_state text; v_matched int := 0; v_exc int := 0;
  v_in bigint := 0; v_out bigint := 0; v_fee bigint := 0; v_ref bigint; v_miss record;
begin
  select * into run from public.reconciliation_runs where id = p_run for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if run.state = 'closed' then raise exception 'RUN_CLOSED'; end if;
  for it in select * from public.reconciliation_items where run_id = p_run order by created_at loop
    v_id := null; v_amt := null; v_state := 'missing_internal';
    if it.direction = 'out' then
      select id, amount_minor into v_id, v_amt from public.payout_requests
        where provider_code = run.provider_code and provider_txn_ref = it.provider_line_ref;
      if found then
        v_state := case when v_amt = it.amount_minor and it.currency = (select currency from public.payout_requests where id = v_id)
                        then 'matched' else 'mismatch' end;
        if v_state = 'matched' then
          update public.reconciliation_items set internal_resource_type = 'payout_request', internal_resource_id = v_id,
            match_state = 'matched', exception_code = null where id = it.id;
        end if;
      end if;
      v_out := v_out + it.amount_minor;
    elsif it.direction = 'in' then
      select id, amount_minor into v_id, v_amt from public.campaign_funding_events
        where provider_code = run.provider_code and provider_txn_ref = it.provider_line_ref and kind = 'funding' and status = 'settled';
      if found then
        v_state := case when v_amt = it.amount_minor then 'matched' else 'mismatch' end;
        if v_state = 'matched' then
          update public.reconciliation_items set internal_resource_type = 'campaign_funding_event', internal_resource_id = v_id,
            match_state = 'matched', exception_code = null where id = it.id;
        end if;
      else
        select pay.id, pay.amount_minor into v_id, v_amt from public.membership_payments pay
          where pay.provider_code = run.provider_code and pay.provider_ref = it.provider_line_ref and pay.state = 'settled';
        if found then
          v_state := case when v_amt = it.amount_minor then 'matched' else 'mismatch' end;
          if v_state = 'matched' then
            update public.reconciliation_items set internal_resource_type = 'membership_payment', internal_resource_id = v_id,
              match_state = 'matched', exception_code = null where id = it.id;
          end if;
        end if;
      end if;
      v_in := v_in + it.amount_minor;
    elsif it.direction in ('fee','refund') then
      v_fee := v_fee + it.amount_minor; v_state := 'unclassified';
    end if;
    if v_state <> 'matched' then
      update public.reconciliation_items set internal_resource_type = case when v_id is not null then internal_resource_type end,
         internal_resource_id = v_id, match_state = v_state, exception_code = upper(v_state),
         due_at = coalesce(due_at, now() + interval '2 days') where id = it.id;
      v_exc := v_exc + 1;
    else
      v_matched := v_matched + 1;
      -- provider says it settled: settle ledger for payouts on settle-by-reconciliation routes
      if it.direction = 'out' then
        begin
          perform public.payout_settle_ledger(v_id, 'recon:' || p_run || ':' || it.provider_line_ref, 'system', null, 'recon');
        exception when others then
          -- payout not yet 'paid' etc: leave matched; settlement happens when paid status arrives
          null;
        end;
      end if;
    end if;
  end loop;

  -- internal settled items with no provider line in the period => missing_provider
  for v_miss in
    select 'payout_request'::text rt, pr.id id, pr.provider_txn_ref ref, pr.amount_minor amt from public.payout_requests pr
      where pr.provider_code = run.provider_code and pr.currency = run.currency and pr.state = 'paid'
        and pr.paid_at >= run.period_start and pr.paid_at < run.period_end and pr.provider_txn_ref is not null
        and not exists (select 1 from public.reconciliation_items i where i.run_id = p_run and i.provider_line_ref = pr.provider_txn_ref)
    union all
    select 'campaign_funding_event', f.id, f.provider_txn_ref, f.amount_minor from public.campaign_funding_events f
      where f.provider_code = run.provider_code and f.currency = run.currency and f.status = 'settled' and f.kind = 'funding'
        and f.settled_at >= run.period_start and f.settled_at < run.period_end and f.provider_txn_ref is not null
        and not exists (select 1 from public.reconciliation_items i where i.run_id = p_run and i.provider_line_ref = f.provider_txn_ref)
  loop
    insert into public.reconciliation_items (run_id, provider_line_ref, internal_resource_type, internal_resource_id, direction,
        amount_minor, currency, match_state, exception_code, due_at)
    values (p_run, 'MISSING:' || v_miss.ref, v_miss.rt, v_miss.id, case when v_miss.rt = 'payout_request' then 'out' else 'in' end,
        v_miss.amt, run.currency, 'missing_provider', 'MISSING_PROVIDER', now() + interval '2 days')
    on conflict do nothing;
    v_exc := v_exc + 1;
  end loop;

  -- control total: opening + receipts - payouts - fees/refunds = closing
  v_ref := run.opening_minor + v_in - v_out - v_fee;
  update public.reconciliation_runs set state = 'matched', matched_count = v_matched, exception_count = v_exc,
      variance_minor = run.closing_minor - v_ref where id = p_run;
  return jsonb_build_object('matched', v_matched, 'exceptions', v_exc, 'variance_minor', run.closing_minor - v_ref);
end $$;

create or replace function public.recon_resolve_item(p_item uuid, p_resolution text, p_actor uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_resolution is null or length(trim(p_resolution)) = 0 then raise exception 'EVIDENCE_REQUIRED'; end if;
  update public.reconciliation_items set resolution_ref = p_resolution, resolved_at = now(), assigned_to = coalesce(assigned_to, p_actor)
    where id = p_item and match_state <> 'matched' and resolved_at is null;
end $$;

create or replace function public.recon_close_run(p_run uuid, p_approver uuid, p_variance_note text) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare run public.reconciliation_runs; v_open int;
begin
  select * into run from public.reconciliation_runs where id = p_run for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if run.state = 'closed' then return; end if;
  if run.state <> 'matched' then raise exception 'RUN_NOT_MATCHED'; end if;
  if run.imported_by = p_approver then raise exception 'DUAL_CONTROL_REQUIRED'; end if;
  select count(*) into v_open from public.reconciliation_items
    where run_id = p_run and match_state <> 'matched' and resolved_at is null;
  if v_open > 0 then raise exception 'EXCEPTIONS_OPEN'; end if;
  if run.variance_minor <> 0 and (p_variance_note is null or length(trim(p_variance_note)) < 5) then
    raise exception 'VARIANCE_UNEXPLAINED';
  end if;
  update public.reconciliation_runs set state = 'closed', approved_by = p_approver, closed_at = now(),
      variance_note = p_variance_note where id = p_run;
end $$;
