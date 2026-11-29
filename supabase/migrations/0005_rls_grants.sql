-- =====================================================================
-- 0005_rls_grants.sql : RLS on EVERY table, least-privilege grants
-- Clients (anon/authenticated) only read safe projections of their own data.
-- All mutations, ledger access, KYC decisions, payout execution: trusted backend.
-- =====================================================================

-- 1. RLS everywhere (including backend-only tables)
do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', t.tablename);
  end loop;
end $$;

-- 2. Remove all default client privileges, then grant narrowly
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;

-- 3. Safe public projection: market capability labels only (no legal refs / approvers)
create or replace view public.market_public as
  select c.code as country_code, c.name, c.region, c.calling_code,
         coalesce(m.state, 'not_ready') as state,
         coalesce(m.registration_enabled, false) as registration_enabled,
         coalesce(m.tasks_enabled, false) as tasks_enabled,
         coalesce(m.membership_enabled, false) as membership_enabled,
         coalesce(m.advertiser_funding_enabled, false) as advertiser_funding_enabled,
         coalesce(m.payout_enabled, false) as payout_enabled,
         m.payout_currency
  from public.countries c
  left join lateral (
    select * from public.country_market_controls x
    where x.country_code = c.code and x.state = 'approved'
      and x.effective_from <= now() and (x.effective_to is null or x.effective_to > now())
    order by x.version desc limit 1) m on true
  where c.active_in_directory;

grant select on public.market_public to anon, authenticated;

-- 4. Policies (participant / advertiser own-data reads)
create policy countries_read on public.countries for select to anon, authenticated using (active_in_directory);
grant select (code, name, region, calling_code, default_locale) on public.countries to anon, authenticated;

create policy profile_read_own on public.profiles for select to authenticated using (user_id = auth.uid());
grant select (user_id, country_code, display_name, locale, timezone, account_state, created_at) on public.profiles to authenticated;
-- allow-listed low-risk edits only; legal identity, country, state, email, phone: backend
create policy profile_update_own on public.profiles for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
grant update (display_name, locale, timezone) on public.profiles to authenticated;

create policy consents_read_own on public.user_consents for select to authenticated using (user_id = auth.uid());
grant select (id, document_type, version, accepted_at, withdrawn_at) on public.user_consents to authenticated;

create policy kyc_read_own on public.kyc_cases for select to authenticated using (user_id = auth.uid());
grant select (id, status, country_code, document_type, opened_at, decided_at, decision_reason_safe, expires_at) on public.kyc_cases to authenticated;

create policy dest_read_own on public.payout_destinations for select to authenticated using (user_id = auth.uid());
grant select (id, provider_code, destination_type, masked_label, verification_state, status, verified_at, created_at)
  on public.payout_destinations to authenticated;

create policy assignments_read_own on public.task_assignments for select to authenticated using (user_id = auth.uid());
grant select (id, campaign_id, version_id, status, assigned_at, expires_at, submitted_at, verified_at,
              reward_amount_minor, reward_currency, points_awarded, terms_snapshot) on public.task_assignments to authenticated;

create policy submissions_read_own on public.task_submissions for select to authenticated using (user_id = auth.uid());
grant select (id, assignment_id, submitted_at, status, reason_code, decided_at) on public.task_submissions to authenticated;

create policy awards_read_own on public.reward_awards for select to authenticated using (user_id = auth.uid());
grant select (id, assignment_id, campaign_id, amount_minor, currency, points_awarded, awarded_at) on public.reward_awards to authenticated;

create policy payouts_read_own on public.payout_requests for select to authenticated using (user_id = auth.uid());
grant select (id, destination_id, market_code, amount_minor, currency, fee_minor, net_amount_minor, state,
              requested_at, paid_at, settled_at, failed_at, failure_code_safe) on public.payout_requests to authenticated;

create policy memberships_read_own on public.memberships for select to authenticated using (user_id = auth.uid());
grant select (id, product_id, state, starts_at, ends_at, auto_renew, cancelled_at) on public.memberships to authenticated;

create policy membership_payments_read_own on public.membership_payments for select to authenticated
  using (exists (select 1 from public.memberships m where m.id = membership_id and m.user_id = auth.uid()));
grant select (id, membership_id, amount_minor, currency, tax_minor, state, paid_at, refunded_minor) on public.membership_payments to authenticated;

create policy membership_products_read on public.membership_products for select to anon, authenticated
  using (published_at is not null and active_from <= now() and (active_to is null or active_to > now()));
grant select (id, code, version, display_name, feature_entitlements, price_minor, currency, billing_period, term_days,
              renewal_rule, cancellation_rule, refund_rule, country_code) on public.membership_products to anon, authenticated;

create policy notifications_read_own on public.notifications for select to authenticated using (user_id = auth.uid());
grant select (id, template_code, locale, channel, related_resource_type, related_resource_id, state, queued_at, sent_at)
  on public.notifications to authenticated;

create policy support_read_own on public.support_cases for select to authenticated using (user_id = auth.uid());
grant select (id, category, priority, state, subject, opened_at, due_at, resolved_at, outcome_code) on public.support_cases to authenticated;

-- Advertiser tenancy: members read only their own advertiser / campaigns / funding
create policy adv_member_read on public.advertiser_members for select to authenticated using (user_id = auth.uid() and revoked_at is null);
grant select (advertiser_id, role, accepted_at) on public.advertiser_members to authenticated;

create or replace function public.is_advertiser_member(p_adv uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from public.advertiser_members
                  where advertiser_id = p_adv and user_id = auth.uid() and revoked_at is null) $$;
grant execute on function public.is_advertiser_member(uuid) to authenticated;

create policy adv_read on public.advertisers for select to authenticated using (public.is_advertiser_member(id));
grant select (id, legal_name, trading_name, registration_country, status, created_at) on public.advertisers to authenticated;
create policy camp_read on public.campaigns for select to authenticated using (public.is_advertiser_member(advertiser_id));
grant select (id, advertiser_id, country_code, internal_name, objective, state, starts_at, ends_at, created_at) on public.campaigns to authenticated;
create policy camp_ver_read on public.campaign_versions for select to authenticated
  using (exists (select 1 from public.campaigns c where c.id = campaign_id and public.is_advertiser_member(c.advertiser_id)));
grant select (id, campaign_id, version, country_code, task_type, title, instructions, reward_currency,
              reward_amount_minor, fee_minor, advertiser_charge_minor, max_outcomes, moderation_status, valid_from, valid_to)
  on public.campaign_versions to authenticated;
create policy funding_read on public.campaign_funding_events for select to authenticated using (public.is_advertiser_member(advertiser_id));
grant select (id, campaign_id, kind, amount_minor, currency, status, settled_at, created_at) on public.campaign_funding_events to authenticated;

-- Everything else (ledger_*, fx_trades, risk_*, admin_audit_events, idempotency_keys, outbox_events,
-- provider_webhook_events, reconciliation_*, user_roles, kyc_documents, payout_quotes/attempts,
-- reservations, market controls, provider_configs, ...) has RLS enabled and NO client policy/grant.

-- 5. Backend role gets EXECUTE on the controlled functions; ledger tables are read-only to it
--    (writes only via post_journal, a SECURITY DEFINER function owned by the migration role).
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin bypassrls;
  end if;
end $$;
grant usage on schema public to service_role;
grant execute on all functions in schema public to service_role;
revoke execute on function public.is_advertiser_member(uuid) from public;
grant execute on function public.is_advertiser_member(uuid) to authenticated, service_role;
alter default privileges in schema public grant execute on functions to service_role;

grant select, insert, update, delete on all tables in schema public to service_role;
revoke insert, update, delete, truncate on public.ledger_journals, public.ledger_lines, public.ledger_balances,
  public.admin_audit_events, public.reward_awards, public.fx_trades from service_role;
-- balances/journals/awards/audit are written only inside SECURITY DEFINER functions
grant select on all sequences in schema public to service_role;
