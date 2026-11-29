-- Active paid ranks set a minimum payout at 75% of the published price,
-- with the licensed payout provider's minimum remaining a hard floor.
-- Users without an active rank keep the provider minimum.
create or replace function public.payout_terms_for_user(p_user uuid)
returns table(
  minimum_minor bigint,
  currency char(3),
  provider_minimum_minor bigint,
  membership_name text,
  membership_price_minor bigint
)
language sql stable security definer set search_path = public, pg_temp as $$
  select greatest(
           cfg.payout_min_minor,
           coalesce(ceil(mp.price_minor::numeric * 0.75)::bigint, cfg.payout_min_minor)
         )::bigint,
         cfg.currency,
         cfg.payout_min_minor,
         mp.display_name,
         mp.price_minor
    from public.profiles p
    join lateral public.market_current(p.country_code) market on true
    join public.provider_configs cfg on cfg.id = market.provider_config_id and cfg.status = 'active'
    left join lateral (
      select product.display_name, product.price_minor
        from public.memberships membership
        join public.membership_products product on product.id = membership.product_id
       where membership.user_id = p_user
         and membership.state = 'active'
         and membership.starts_at <= now()
         and membership.ends_at > now()
         and product.country_code = p.country_code
         and product.currency = cfg.currency
       order by membership.starts_at desc
       limit 1
    ) mp on true
   where p.user_id = p_user
$$;

revoke all on function public.payout_terms_for_user(uuid) from public, anon, authenticated;
grant execute on function public.payout_terms_for_user(uuid) to service_role;

-- Enforce the same minimum inside quote creation; the client cannot lower it.
create or replace function public.create_payout_quote(p_user uuid, p_destination uuid, p_amount bigint,
  p_idem text, p_request_id text) returns public.payout_quotes
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.payout_quotes; p public.profiles; d public.payout_destinations; m public.country_market_controls;
  cfg public.provider_configs; v_gate text; v_acct uuid; v_avail bigint; v_fee bigint; v_minimum bigint;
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
  select terms.minimum_minor into v_minimum from public.payout_terms_for_user(p_user) terms;
  if v_minimum is null then raise exception 'MARKET_PAYOUT_DISABLED'; end if;
  if p_amount < v_minimum then raise exception 'BELOW_PAYOUT_MINIMUM'; end if;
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

revoke all on function public.create_payout_quote(uuid, uuid, bigint, text, text) from public, anon, authenticated;
grant execute on function public.create_payout_quote(uuid, uuid, bigint, text, text) to service_role;

-- Never let a sandbox/mock case satisfy a real identity gate, including old
-- local cases that may have been manually marked approved.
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
         and provider_code <> 'mock'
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
