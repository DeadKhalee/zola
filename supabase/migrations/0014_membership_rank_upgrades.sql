-- Incremental rank upgrades. The member pays the target price less the current rank price.
-- The higher task allowance is applied only after the provider settles the difference.
-- Upgrades do not extend the current membership term or modify reward balances.
begin;

alter table public.membership_payments
  add column service_starts_at timestamptz,
  add column service_ends_at timestamptz,
  add constraint membership_payment_service_window_valid
    check (service_ends_at is null or service_starts_at is null or service_ends_at > service_starts_at);

create table public.membership_upgrades (
  id                 uuid primary key default gen_random_uuid(),
  membership_id      uuid not null references public.memberships(id) on delete restrict,
  from_product_id    uuid not null references public.membership_products(id) on delete restrict,
  to_product_id      uuid not null references public.membership_products(id) on delete restrict,
  payment_id         uuid not null unique references public.membership_payments(id) on delete restrict,
  amount_minor       bigint not null check (amount_minor > 0),
  currency           char(3) not null references public.currencies(code),
  state              text not null default 'pending' check (state in ('pending','settled','failed','cancelled')),
  created_at         timestamptz not null default now(),
  settled_at         timestamptz,
  check (from_product_id <> to_product_id)
);
create unique index membership_one_pending_upgrade_idx
  on public.membership_upgrades(membership_id) where state='pending';
create index membership_upgrades_membership_idx on public.membership_upgrades(membership_id, created_at desc);
alter table public.membership_upgrades enable row level security;
revoke all on public.membership_upgrades from public, anon, authenticated, service_role;
-- The API runs with service_role and needs read-only access for member and admin views.
-- Mutations remain restricted to the SECURITY DEFINER checkout/settlement functions.
grant select on public.membership_upgrades to service_role;

create or replace function public.create_membership_upgrade_checkout(
  p_user uuid, p_membership uuid, p_product uuid, p_provider text, p_idem text
) returns public.membership_payments
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  pay public.membership_payments;
  current_membership public.memberships;
  current_product public.membership_products;
  target_product public.membership_products;
  profile public.profiles;
  amount_due bigint;
  gate text;
begin
  perform pg_advisory_xact_lock(hashtextextended('membership-checkout:' || p_user::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('membership-upgrade:' || p_membership::text, 0));
  select * into pay from public.membership_payments where idempotency_key=p_idem;
  if found then return pay; end if;

  gate := public.user_gate_check(p_user, 'membership');
  if gate is not null then raise exception '%', gate; end if;
  select * into profile from public.profiles where user_id=p_user;
  select * into current_membership from public.memberships
   where id=p_membership and user_id=p_user for update;
  if not found or current_membership.state <> 'active' or current_membership.ends_at <= now() then
    raise exception 'MEMBERSHIP_UPGRADE_NOT_AVAILABLE' using errcode='P0001';
  end if;
  select * into current_product from public.membership_products where id=current_membership.product_id;
  select * into target_product from public.membership_products
   where id=p_product and published_at is not null and active_from <= now() and (active_to is null or active_to > now());
  if not found or target_product.country_code <> profile.country_code
      or target_product.country_code <> current_product.country_code
      or target_product.currency <> current_product.currency
      or target_product.billing_period <> current_product.billing_period
      or target_product.term_days <> current_product.term_days then
    raise exception 'PRODUCT_NOT_AVAILABLE' using errcode='P0001';
  end if;
  if coalesce((target_product.feature_entitlements->>'daily_task_limit')::int, 1)
       <= coalesce((current_product.feature_entitlements->>'daily_task_limit')::int, 1)
     or target_product.price_minor <= current_product.price_minor then
    raise exception 'MEMBERSHIP_UPGRADE_NOT_ELIGIBLE' using errcode='P0001';
  end if;
  if exists (select 1 from public.membership_payments where membership_id=p_membership and state='pending')
     or exists (select 1 from public.membership_upgrades where membership_id=p_membership and state='pending') then
    raise exception 'MEMBERSHIP_UPGRADE_PENDING' using errcode='P0001';
  end if;

  amount_due := target_product.price_minor - current_product.price_minor;
  insert into public.membership_payments (membership_id, provider_code, amount_minor, currency, idempotency_key)
  values (p_membership, p_provider, amount_due, target_product.currency, p_idem)
  returning * into pay;
  insert into public.membership_upgrades (membership_id, from_product_id, to_product_id, payment_id, amount_minor, currency)
  values (p_membership, current_product.id, target_product.id, pay.id, amount_due, target_product.currency);
  return pay;
end $$;
revoke all on function public.create_membership_upgrade_checkout(uuid,uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.create_membership_upgrade_checkout(uuid,uuid,uuid,text,text) to service_role;

-- Do not let an expired membership's abandoned upgrade checkout race a fresh purchase.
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
  update public.memberships set state = 'expired' where user_id = p_user and state = 'active' and ends_at <= now();
  if exists (select 1 from public.memberships where user_id = p_user and state = 'active' and ends_at > now()) then
    raise exception 'MEMBERSHIP_ALREADY_ACTIVE' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.memberships where user_id = p_user and state = 'pending')
     or exists (select 1 from public.membership_upgrades u join public.memberships m on m.id=u.membership_id
                 where m.user_id=p_user and u.state='pending') then
    raise exception 'MEMBERSHIP_CHECKOUT_PENDING' using errcode = 'P0001';
  end if;
  insert into public.memberships (id, user_id, product_id, provider_code, state, auto_renew)
  values (m, p_user, prod.id, p_provider, 'pending', prod.billing_period <> 'one_time');
  insert into public.membership_payments (membership_id, provider_code, amount_minor, currency, idempotency_key)
  values (m, p_provider, prod.price_minor, prod.currency, p_idem) returning * into pay;
  return pay;
end $$;
revoke all on function public.create_membership_checkout(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.create_membership_checkout(uuid,uuid,text,text) to service_role;

create or replace function public.settle_membership_payment(p_provider text, p_provider_ref text, p_payment uuid,
  p_amount bigint, p_currency char, p_tax bigint, p_fee bigint, p_request_id text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  pay public.membership_payments;
  membership public.memberships;
  product public.membership_products;
  upgrade public.membership_upgrades;
  cash_account uuid;
  deferred_account uuid;
  tax_account uuid;
  journal_id uuid;
  journal_lines jsonb;
  service_end timestamptz;
begin
  select * into pay from public.membership_payments where id=p_payment for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if pay.state='settled' then return 'already_settled'; end if;
  if pay.amount_minor <> p_amount or pay.currency <> p_currency then raise exception 'AMOUNT_MISMATCH'; end if;
  select * into membership from public.memberships where id=pay.membership_id for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  select * into upgrade from public.membership_upgrades where payment_id=pay.id for update;

  if found then
    if upgrade.state <> 'pending' or membership.product_id <> upgrade.from_product_id
       or membership.state <> 'active' or membership.ends_at <= now() then
      raise exception 'MEMBERSHIP_UPGRADE_NOT_AVAILABLE' using errcode='P0001';
    end if;
    select * into product from public.membership_products where id=upgrade.to_product_id;
    service_end := membership.ends_at;
  else
    select * into product from public.membership_products where id=membership.product_id;
    service_end := now() + make_interval(days => product.term_days);
  end if;

  cash_account := public.ledger_account('CASH_CLEARING', pay.currency, 'provider', null, null, p_provider);
  deferred_account := public.ledger_account('MEMBERSHIP_DEFERRED_REVENUE', pay.currency);
  journal_lines := jsonb_build_array(jsonb_build_object('account_id', cash_account, 'debit', pay.amount_minor, 'credit', 0));
  if coalesce(p_tax, 0) > 0 then
    tax_account := public.ledger_account('TAX_PAYABLE', pay.currency);
    journal_lines := journal_lines || jsonb_build_array(
      jsonb_build_object('account_id', deferred_account, 'debit', 0, 'credit', pay.amount_minor - p_tax),
      jsonb_build_object('account_id', tax_account, 'debit', 0, 'credit', p_tax));
  else
    journal_lines := journal_lines || jsonb_build_array(jsonb_build_object('account_id', deferred_account, 'debit', 0, 'credit', pay.amount_minor));
  end if;
  journal_id := public.post_journal(
    case when upgrade.id is null then 'membership_payment' else 'membership_upgrade_payment' end,
    pay.id::text,
    case when upgrade.id is null then 'membership_pay:' || pay.id else 'membership_upgrade_pay:' || pay.id end,
    pay.currency, journal_lines, 'provider', null, 'MEMBERSHIP_PAID', p_request_id);
  update public.membership_payments set state='settled', provider_ref=p_provider_ref, paid_at=now(),
    tax_minor=coalesce(p_tax,0), fee_minor=coalesce(p_fee,0), ledger_journal_id=journal_id,
    service_starts_at=case when upgrade.id is null then now() else membership.starts_at end,
    service_ends_at=service_end
   where id=pay.id;
  if upgrade.id is null then
    update public.memberships set state='active', starts_at=now(), ends_at=service_end, purchase_journal_id=journal_id where id=membership.id;
  else
    update public.memberships set product_id=upgrade.to_product_id where id=membership.id;
    update public.membership_upgrades set state='settled', settled_at=now() where id=upgrade.id;
  end if;
  return case when upgrade.id is null then 'settled' else 'upgrade_settled' end;
end $$;
revoke all on function public.settle_membership_payment(text,text,uuid,bigint,char,bigint,bigint,text) from public, anon, authenticated;
grant execute on function public.settle_membership_payment(text,text,uuid,bigint,char,bigint,bigint,text) to service_role;

create or replace function public.recognize_membership_revenue(p_as_of timestamptz default now()) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare r record; net_amount bigint; target_minor bigint; delta_minor bigint; count_recognized int := 0; deferred_account uuid; revenue_account uuid; fraction numeric;
begin
  for r in select pay.*, coalesce(pay.service_starts_at, m.starts_at) as recognition_start,
                   coalesce(pay.service_ends_at, m.ends_at) as recognition_end
              from public.membership_payments pay join public.memberships m on m.id=pay.membership_id
             where pay.state='settled' and coalesce(pay.service_starts_at, m.starts_at) is not null
               and pay.recognized_minor < pay.amount_minor - pay.tax_minor
             for update of pay skip locked loop
    net_amount := r.amount_minor - r.tax_minor;
    fraction := least(1, greatest(0, extract(epoch from (p_as_of-r.recognition_start)) /
      nullif(extract(epoch from (r.recognition_end-r.recognition_start)),0)));
    target_minor := floor(net_amount * fraction);
    delta_minor := target_minor-r.recognized_minor;
    if delta_minor > 0 then
      deferred_account := public.ledger_account('MEMBERSHIP_DEFERRED_REVENUE',r.currency);
      revenue_account := public.ledger_account('MEMBERSHIP_REVENUE',r.currency);
      perform public.post_journal('membership_revenue',r.id::text,
        'memrev:' || r.id || ':' || to_char(p_as_of,'YYYYMMDD'),r.currency,
        jsonb_build_array(jsonb_build_object('account_id',deferred_account,'debit',delta_minor,'credit',0),
                          jsonb_build_object('account_id',revenue_account,'debit',0,'credit',delta_minor)),
        'system',null,'MEMBERSHIP_EARNED',null);
      update public.membership_payments set recognized_minor=recognized_minor+delta_minor where id=r.id;
      count_recognized := count_recognized+1;
    end if;
  end loop;
  update public.memberships set state='expired' where state='active' and ends_at<=p_as_of and not auto_renew;
  return count_recognized;
end $$;
revoke all on function public.recognize_membership_revenue(timestamptz) from public, anon, authenticated;
grant execute on function public.recognize_membership_revenue(timestamptz) to service_role;

commit;
