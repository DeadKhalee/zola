-- Paid rank selections remain inactive until an administrator reviews and approves them.
begin;

alter table public.memberships
  add column approval_state text not null default 'not_required',
  add column approved_by uuid references auth.users(id),
  add column approved_at timestamptz,
  add column approval_reason text,
  add constraint memberships_approval_state_check
    check (approval_state in ('not_required','pending_payment','pending_approval','approved'));

update public.memberships m
   set approval_state = case
     when m.state = 'active' then 'approved'
     when m.state = 'pending' and exists (
       select 1 from public.membership_payments pay where pay.membership_id=m.id and pay.state='settled'
     ) then 'pending_approval'
     when m.state = 'pending' then 'pending_payment'
     else 'not_required'
   end;
alter table public.memberships alter column approval_state set default 'pending_payment';
update public.membership_payments pay
   set service_starts_at=m.starts_at, service_ends_at=m.ends_at
  from public.memberships m
 where m.id=pay.membership_id and pay.state='settled' and pay.service_starts_at is null
   and m.state in ('active','expired') and m.starts_at is not null and m.ends_at is not null;
create index memberships_approval_queue_idx on public.memberships(approval_state, created_at) where state='pending';

alter table public.membership_upgrades
  drop constraint membership_upgrades_state_check,
  add constraint membership_upgrades_state_check
    check (state in ('pending','pending_approval','settled','failed','cancelled')),
  add column approved_by uuid references auth.users(id),
  add column approved_at timestamptz,
  add column approval_reason text;
drop index if exists public.membership_one_pending_upgrade_idx;
create unique index membership_one_pending_upgrade_idx
  on public.membership_upgrades(membership_id) where state in ('pending','pending_approval');
create index membership_upgrade_approval_queue_idx
  on public.membership_upgrades(state, created_at) where state='pending_approval';

create or replace function public.create_membership_checkout(p_user uuid, p_product uuid, p_provider text, p_idem text)
returns public.membership_payments
language plpgsql security definer set search_path = public, pg_temp as $$
declare pay public.membership_payments; prod public.membership_products; m uuid := gen_random_uuid(); v_gate text; pf public.profiles;
begin
  perform pg_advisory_xact_lock(hashtextextended('membership-checkout:' || p_user::text, 0));
  select * into pay from public.membership_payments where idempotency_key=p_idem;
  if found then return pay; end if;
  v_gate := public.user_gate_check(p_user, 'membership');
  if v_gate is not null then raise exception '%', v_gate; end if;
  select * into pf from public.profiles where user_id=p_user;
  select * into prod from public.membership_products where id=p_product and published_at is not null
    and active_from <= now() and (active_to is null or active_to > now());
  if not found or prod.country_code <> pf.country_code then raise exception 'PRODUCT_NOT_AVAILABLE'; end if;
  update public.memberships set state='expired' where user_id=p_user and state='active' and ends_at <= now();
  if exists (select 1 from public.memberships where user_id=p_user and state='active' and ends_at > now()) then
    raise exception 'MEMBERSHIP_ALREADY_ACTIVE' using errcode='P0001';
  end if;
  if exists (select 1 from public.memberships where user_id=p_user and state='pending')
     or exists (select 1 from public.membership_upgrades u join public.memberships m on m.id=u.membership_id
                 where m.user_id=p_user and u.state in ('pending','pending_approval')) then
    raise exception 'MEMBERSHIP_CHECKOUT_PENDING' using errcode='P0001';
  end if;
  insert into public.memberships (id,user_id,product_id,provider_code,state,auto_renew,approval_state)
  values (m,p_user,prod.id,p_provider,'pending',prod.billing_period <> 'one_time','pending_payment');
  insert into public.membership_payments (membership_id,provider_code,amount_minor,currency,idempotency_key)
  values (m,p_provider,prod.price_minor,prod.currency,p_idem) returning * into pay;
  return pay;
end $$;
revoke all on function public.create_membership_checkout(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.create_membership_checkout(uuid,uuid,text,text) to service_role;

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
  select * into current_membership from public.memberships where id=p_membership and user_id=p_user for update;
  if not found or current_membership.state <> 'active' or current_membership.ends_at <= now() then
    raise exception 'MEMBERSHIP_UPGRADE_NOT_AVAILABLE' using errcode='P0001';
  end if;
  select * into current_product from public.membership_products where id=current_membership.product_id;
  select * into target_product from public.membership_products
   where id=p_product and published_at is not null and active_from <= now() and (active_to is null or active_to > now());
  if not found or target_product.country_code <> profile.country_code or target_product.country_code <> current_product.country_code
      or target_product.currency <> current_product.currency or target_product.billing_period <> current_product.billing_period
      or target_product.term_days <> current_product.term_days then
    raise exception 'PRODUCT_NOT_AVAILABLE' using errcode='P0001';
  end if;
  if coalesce((target_product.feature_entitlements->>'daily_task_limit')::int,1) <= coalesce((current_product.feature_entitlements->>'daily_task_limit')::int,1)
     or target_product.price_minor <= current_product.price_minor then
    raise exception 'MEMBERSHIP_UPGRADE_NOT_ELIGIBLE' using errcode='P0001';
  end if;
  if exists (select 1 from public.membership_payments where membership_id=p_membership and state='pending')
     or exists (select 1 from public.membership_upgrades where membership_id=p_membership and state in ('pending','pending_approval')) then
    raise exception 'MEMBERSHIP_UPGRADE_PENDING' using errcode='P0001';
  end if;
  amount_due := target_product.price_minor-current_product.price_minor;
  insert into public.membership_payments (membership_id,provider_code,amount_minor,currency,idempotency_key)
  values (p_membership,p_provider,amount_due,target_product.currency,p_idem) returning * into pay;
  insert into public.membership_upgrades (membership_id,from_product_id,to_product_id,payment_id,amount_minor,currency)
  values (p_membership,current_product.id,target_product.id,pay.id,amount_due,target_product.currency);
  return pay;
end $$;
revoke all on function public.create_membership_upgrade_checkout(uuid,uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.create_membership_upgrade_checkout(uuid,uuid,uuid,text,text) to service_role;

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
  else
    if membership.state not in ('pending','cancelled') then
      raise exception 'MEMBERSHIP_APPROVAL_NOT_PENDING' using errcode='P0001';
    end if;
    select * into product from public.membership_products where id=membership.product_id;
  end if;

  cash_account := public.ledger_account('CASH_CLEARING',pay.currency,'provider',null,null,p_provider);
  deferred_account := public.ledger_account('MEMBERSHIP_DEFERRED_REVENUE',pay.currency);
  journal_lines := jsonb_build_array(jsonb_build_object('account_id',cash_account,'debit',pay.amount_minor,'credit',0));
  if coalesce(p_tax,0) > 0 then
    tax_account := public.ledger_account('TAX_PAYABLE',pay.currency);
    journal_lines := journal_lines || jsonb_build_array(
      jsonb_build_object('account_id',deferred_account,'debit',0,'credit',pay.amount_minor-p_tax),
      jsonb_build_object('account_id',tax_account,'debit',0,'credit',p_tax));
  else
    journal_lines := journal_lines || jsonb_build_array(jsonb_build_object('account_id',deferred_account,'debit',0,'credit',pay.amount_minor));
  end if;
  journal_id := public.post_journal(
    case when upgrade.id is null then 'membership_payment' else 'membership_upgrade_payment' end,
    pay.id::text,
    case when upgrade.id is null then 'membership_pay:' || pay.id else 'membership_upgrade_pay:' || pay.id end,
    pay.currency,journal_lines,'provider',null,'MEMBERSHIP_PAID',p_request_id);
  update public.membership_payments set state='settled',provider_ref=p_provider_ref,paid_at=now(),
    tax_minor=coalesce(p_tax,0),fee_minor=coalesce(p_fee,0),ledger_journal_id=journal_id,
    service_starts_at=null,service_ends_at=null where id=pay.id;
  if upgrade.id is null then
    update public.memberships set state='pending',approval_state='pending_approval',starts_at=null,ends_at=null,
      purchase_journal_id=journal_id where id=membership.id;
    return 'membership_pending_approval';
  end if;
  update public.membership_upgrades set state='pending_approval',settled_at=now() where id=upgrade.id;
  return 'upgrade_pending_approval';
end $$;
revoke all on function public.settle_membership_payment(text,text,uuid,bigint,char,bigint,bigint,text) from public, anon, authenticated;
grant execute on function public.settle_membership_payment(text,text,uuid,bigint,char,bigint,bigint,text) to service_role;

create or replace function public.approve_membership_payment(p_payment uuid,p_actor uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare
  pay public.membership_payments;
  membership public.memberships;
  upgrade public.membership_upgrades;
  product public.membership_products;
  v_approved_at timestamptz := now();
begin
  if p_actor is null or p_reason is null or length(trim(p_reason)) < 3 then raise exception 'REASON_REQUIRED'; end if;
  select * into pay from public.membership_payments where id=p_payment for update;
  if not found then raise exception 'MEMBERSHIP_PAYMENT_NOT_SETTLED' using errcode='P0001'; end if;
  if pay.state <> 'settled' then raise exception 'MEMBERSHIP_PAYMENT_NOT_SETTLED' using errcode='P0001'; end if;
  select * into membership from public.memberships where id=pay.membership_id for update;
  if not found then raise exception 'MEMBERSHIP_APPROVAL_NOT_PENDING' using errcode='P0001'; end if;
  if membership.user_id=p_actor then raise exception 'MEMBERSHIP_APPROVAL_NOT_ALLOWED' using errcode='P0001'; end if;
  select * into upgrade from public.membership_upgrades where payment_id=pay.id for update;
  if found then
    if upgrade.state <> 'pending_approval' or membership.state <> 'active' or membership.ends_at <= v_approved_at
       or membership.product_id <> upgrade.from_product_id then
      raise exception 'MEMBERSHIP_APPROVAL_NOT_PENDING' using errcode='P0001';
    end if;
    select * into product from public.membership_products where id=upgrade.to_product_id;
    update public.memberships set product_id=product.id where id=membership.id;
    update public.membership_upgrades set state='settled',approved_by=p_actor,approved_at=v_approved_at,approval_reason=trim(p_reason)
      where id=upgrade.id;
    update public.membership_payments set service_starts_at=membership.starts_at,service_ends_at=membership.ends_at where id=pay.id;
    return jsonb_build_object('kind','rank_upgrade','membership_id',membership.id,'user_id',membership.user_id,
      'payment_id',pay.id,'rank_name',product.display_name,'state','active','ends_at',membership.ends_at);
  end if;
  if membership.state <> 'pending' or membership.approval_state <> 'pending_approval' then
    raise exception 'MEMBERSHIP_APPROVAL_NOT_PENDING' using errcode='P0001';
  end if;
  select * into product from public.membership_products where id=membership.product_id;
  update public.memberships set state='active',approval_state='approved',approved_by=p_actor,approved_at=v_approved_at,
    approval_reason=trim(p_reason),starts_at=v_approved_at,ends_at=v_approved_at+make_interval(days=>product.term_days)
    where id=membership.id;
  update public.membership_payments set service_starts_at=v_approved_at,
    service_ends_at=v_approved_at+make_interval(days=>product.term_days) where id=pay.id;
  return jsonb_build_object('kind','initial_purchase','membership_id',membership.id,'user_id',membership.user_id,
    'payment_id',pay.id,'rank_name',product.display_name,'state','active',
    'starts_at',v_approved_at,'ends_at',v_approved_at+make_interval(days=>product.term_days));
end $$;
revoke all on function public.approve_membership_payment(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.approve_membership_payment(uuid,uuid,text) to service_role;

create or replace function public.cancel_membership(p_user uuid,p_membership uuid,p_reason text)
returns public.memberships language plpgsql security definer set search_path=public,pg_temp as $$
declare m public.memberships;
begin
  select * into m from public.memberships where id=p_membership and user_id=p_user for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if m.state='pending' and exists(select 1 from public.membership_payments where membership_id=m.id and state='settled') then
    raise exception 'MEMBERSHIP_APPROVAL_PENDING' using errcode='P0001';
  end if;
  update public.memberships set auto_renew=false,state=case when state='pending' then 'cancelled' else state end,
    approval_state=case when state='pending' then 'not_required' else approval_state end,
    cancelled_at=now(),cancellation_reason=p_reason where id=m.id returning * into m;
  return m;
end $$;
revoke all on function public.cancel_membership(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.cancel_membership(uuid,uuid,text) to service_role;

create or replace function public.recognize_membership_revenue(p_as_of timestamptz default now()) returns int
language plpgsql security definer set search_path=public,pg_temp as $$
declare r record; net_amount bigint; target_minor bigint; delta_minor bigint; count_recognized int:=0; deferred_account uuid; revenue_account uuid; fraction numeric;
begin
  for r in select pay.*,pay.service_starts_at as recognition_start,pay.service_ends_at as recognition_end
    from public.membership_payments pay
    where pay.state='settled' and pay.service_starts_at is not null and pay.service_ends_at is not null
      and pay.recognized_minor < pay.amount_minor-pay.tax_minor
    for update of pay skip locked loop
    net_amount := r.amount_minor-r.tax_minor;
    fraction := least(1,greatest(0,extract(epoch from (p_as_of-r.recognition_start))/nullif(extract(epoch from (r.recognition_end-r.recognition_start)),0)));
    target_minor := floor(net_amount*fraction);
    delta_minor := target_minor-r.recognized_minor;
    if delta_minor > 0 then
      deferred_account := public.ledger_account('MEMBERSHIP_DEFERRED_REVENUE',r.currency);
      revenue_account := public.ledger_account('MEMBERSHIP_REVENUE',r.currency);
      perform public.post_journal('membership_revenue',r.id::text,'memrev:'||r.id||':'||to_char(p_as_of,'YYYYMMDD'),r.currency,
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
revoke all on function public.recognize_membership_revenue(timestamptz) from public,anon,authenticated;
grant execute on function public.recognize_membership_revenue(timestamptz) to service_role;

commit;
