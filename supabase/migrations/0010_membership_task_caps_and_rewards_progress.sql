-- Membership tiers set only the maximum number of accepted campaign tasks per UTC day.
-- Rewards remain variable, verified, and funded from advertiser campaign budgets.

alter table public.membership_products
  drop constraint if exists membership_no_earning_features;

alter table public.membership_products
  add constraint membership_no_earning_features check (not (feature_entitlements ?| array[
    'earning','earnings','reward','reward_multiplier','multiplier','task_volume','task_access','task_limit',
    'withdrawal','withdrawal_limit','payout_priority','payout_speed','priority']));

alter table public.membership_products
  add constraint membership_daily_task_limit_valid check (
    case
      when not (feature_entitlements ? 'daily_task_limit') then true
      when jsonb_typeof(feature_entitlements->'daily_task_limit') <> 'number' then false
      when feature_entitlements->>'daily_task_limit' !~ '^[0-9]+$' then false
      else (feature_entitlements->>'daily_task_limit')::int between 1 and 25
    end
  );

comment on constraint membership_no_earning_features on public.membership_products is
  'Membership may raise only the daily task acceptance cap; it cannot multiply or guarantee rewards, or change withdrawal terms.';

create or replace function public.task_quota_for_user(p_user uuid)
returns table(daily_limit integer, used_today integer, remaining_today integer, resets_at timestamptz, membership_name text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_now timestamptz := now();
  v_day_start timestamptz;
  v_day_end timestamptz;
  v_limit integer := 1;
  v_used integer := 0;
  v_name text;
begin
  v_day_start := date_trunc('day', v_now at time zone 'UTC') at time zone 'UTC';
  v_day_end := v_day_start + interval '1 day';

  select least(25, greatest(1, coalesce((mp.feature_entitlements->>'daily_task_limit')::int, 1))), mp.display_name
    into v_limit, v_name
    from public.memberships m
    join public.membership_products mp on mp.id = m.product_id
   where m.user_id = p_user and m.state = 'active'
     and m.starts_at <= v_now and m.ends_at > v_now
   order by coalesce((mp.feature_entitlements->>'daily_task_limit')::int, 1) desc, m.starts_at desc
   limit 1;
  if not found then
    v_limit := 1;
    v_name := null;
  end if;

  select count(*)::int into v_used
    from public.task_assignments a
   where a.user_id = p_user and a.assigned_at >= v_day_start and a.assigned_at < v_day_end;

  return query select v_limit, v_used, greatest(0, v_limit - v_used), v_day_end, v_name;
end $$;

create or replace function public.enforce_daily_task_quota()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare q record; v_hour_count integer;
begin
  -- Serialise simultaneous claims for this user; reservations and assignments roll back together on rejection.
  perform pg_advisory_xact_lock(hashtextextended('daily-task-quota:' || new.user_id::text, 0));
  select * into q from public.task_quota_for_user(new.user_id);
  if q.remaining_today <= 0 then
    raise exception 'DAILY_TASK_LIMIT_REACHED' using errcode = 'P0001';
  end if;

  -- Keep the existing abuse guard effective under concurrent assignment requests as well.
  select count(*)::int into v_hour_count
    from public.task_assignments a
   where a.user_id = new.user_id and a.assigned_at > now() - interval '1 hour';
  if v_hour_count >= 20 then
    raise exception 'RATE_LIMITED' using errcode = 'P0001';
  end if;
  return new;
end $$;

create trigger task_assignments_daily_quota
  before insert on public.task_assignments
  for each row execute function public.enforce_daily_task_quota();

create index if not exists task_assignments_user_assigned_idx
  on public.task_assignments (user_id, assigned_at);

revoke all on function public.task_quota_for_user(uuid) from public, anon, authenticated;
grant execute on function public.task_quota_for_user(uuid) to service_role;

-- Local development sandbox only. Live market thresholds must match licensed provider terms.
update public.provider_configs
   set payout_min_minor = 7500000
 where provider_code = 'mock' and country_code = 'MW' and currency = 'MWK' and evidence_ref = 'DEV-ONLY';

-- Prevent accidental overlapping tier purchases. A membership starts only after payment settlement.
create or replace function public.create_membership_checkout(p_user uuid, p_product uuid, p_provider text, p_idem text)
returns public.membership_payments
language plpgsql security definer set search_path = public, pg_temp as $$
declare pay public.membership_payments; prod public.membership_products; m uuid := gen_random_uuid(); v_gate text; pf public.profiles;
begin
  perform pg_advisory_xact_lock(hashtextextended('membership-checkout:' || p_user::text, 0));
  select * into pay from public.membership_payments where idempotency_key = p_idem;
  if found then return pay; end if;

  v_gate := public.user_gate_check(p_user, 'membership');
  if v_gate is not null then raise exception '%', v_gate; end if;
  select * into pf from public.profiles where user_id = p_user;
  select * into prod from public.membership_products where id = p_product and published_at is not null
     and active_from <= now() and (active_to is null or active_to > now());
  if not found or prod.country_code <> pf.country_code then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;

  update public.memberships set state = 'expired'
   where user_id = p_user and state = 'active' and ends_at <= now();
  if exists (select 1 from public.memberships where user_id = p_user and state = 'active' and ends_at > now()) then
    raise exception 'MEMBERSHIP_ALREADY_ACTIVE' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.memberships where user_id = p_user and state = 'pending') then
    raise exception 'MEMBERSHIP_CHECKOUT_PENDING' using errcode = 'P0001';
  end if;

  insert into public.memberships (id, user_id, product_id, provider_code, state, auto_renew)
  values (m, p_user, prod.id, p_provider, 'pending', prod.billing_period <> 'one_time');
  insert into public.membership_payments (membership_id, provider_code, amount_minor, currency, idempotency_key)
  values (m, p_provider, prod.price_minor, prod.currency, p_idem) returning * into pay;
  return pay;
end $$;

revoke all on function public.create_membership_checkout(uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.create_membership_checkout(uuid, uuid, text, text) to service_role;

