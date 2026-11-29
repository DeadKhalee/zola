-- Market activation checklist: compliance + finance must each confirm before a second operator approves (blueprint 2.4, 6.1).
create table public.market_change_confirmations (
  id           uuid primary key default gen_random_uuid(),
  request_id   uuid not null references public.market_change_requests(id),
  confirm_role text not null check (confirm_role in ('compliance','finance')),
  confirmed_by uuid not null,
  evidence_ref text not null,
  created_at   timestamptz not null default now(),
  unique (request_id, confirm_role)
);
alter table public.market_change_confirmations enable row level security;
revoke all on public.market_change_confirmations from anon, authenticated;
grant select, insert on public.market_change_confirmations to service_role;

create or replace function public.market_confirm_change(p_request uuid, p_role text, p_actor uuid, p_evidence text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.market_change_requests;
begin
  select * into r from public.market_change_requests where id = p_request for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if r.status <> 'proposed' then raise exception 'REQUEST_NOT_PENDING'; end if;
  if r.proposed_by = p_actor then raise exception 'DUAL_CONTROL_REQUIRED'; end if;
  if p_evidence is null or length(trim(p_evidence)) = 0 then raise exception 'EVIDENCE_REQUIRED'; end if;
  insert into public.market_change_confirmations (request_id, confirm_role, confirmed_by, evidence_ref)
  values (p_request, p_role, p_actor, p_evidence) on conflict (request_id, confirm_role) do nothing;
end $$;

-- Enabling any capability now also requires BOTH confirmations (disabling/suspending never blocks: fail safe).
create or replace function public.market_approve_change(p_request uuid, p_approver uuid)
returns int language plpgsql security definer set search_path = public, pg_temp as $$
declare r public.market_change_requests; cur public.country_market_controls; v_next int; c jsonb; v_enables boolean;
begin
  select * into r from public.market_change_requests where id = p_request for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if r.status <> 'proposed' then raise exception 'REQUEST_NOT_PENDING'; end if;
  if r.proposed_by = p_approver then raise exception 'DUAL_CONTROL_REQUIRED'; end if;
  c := r.changes;
  v_enables := coalesce(c->>'state','') = 'approved' or exists (
    select 1 from jsonb_each_text(c) e where e.key like '%\_enabled' escape '\' and e.value = 'true');
  if v_enables then
    if (select count(distinct confirm_role) from public.market_change_confirmations where request_id = p_request) < 2
       or exists (select 1 from public.market_change_confirmations where request_id = p_request and confirmed_by = p_approver) then
      raise exception 'CONFIRMATIONS_REQUIRED';
    end if;
  end if;
  select * into cur from public.country_market_controls where country_code = r.country_code and effective_to is null for update;
  v_next := coalesce(cur.version, 0) + 1;
  if cur.country_code is not null then
    update public.country_market_controls set effective_to = now() where country_code = cur.country_code and version = cur.version;
  end if;
  insert into public.country_market_controls (
    country_code, version, state, registration_enabled, tasks_enabled, reward_posting_enabled, membership_enabled,
    advertiser_funding_enabled, payout_enabled, fx_enabled, payout_currency, provider_config_id, effective_from,
    legal_review_ref, approval_ticket, reviewed_at, approved_by, proposed_by, updated_by)
  values (r.country_code, v_next,
    coalesce(c->>'state', cur.state, 'not_ready'),
    coalesce((c->>'registration_enabled')::boolean, cur.registration_enabled, false),
    coalesce((c->>'tasks_enabled')::boolean, cur.tasks_enabled, false),
    coalesce((c->>'reward_posting_enabled')::boolean, cur.reward_posting_enabled, false),
    coalesce((c->>'membership_enabled')::boolean, cur.membership_enabled, false),
    coalesce((c->>'advertiser_funding_enabled')::boolean, cur.advertiser_funding_enabled, false),
    coalesce((c->>'payout_enabled')::boolean, cur.payout_enabled, false),
    coalesce((c->>'fx_enabled')::boolean, cur.fx_enabled, false),
    coalesce(c->>'payout_currency', cur.payout_currency),
    coalesce((c->>'provider_config_id')::uuid, cur.provider_config_id), now(),
    coalesce(c->>'legal_review_ref', cur.legal_review_ref), coalesce(c->>'approval_ticket', cur.approval_ticket),
    now(), p_approver, r.proposed_by, p_approver);
  update public.market_change_requests set status = 'approved', approved_by = p_approver, decided_at = now(), resulting_version = v_next where id = p_request;
  return v_next;
end $$;
revoke all on function public.market_confirm_change(uuid,text,uuid,text) from public, anon, authenticated;
grant execute on function public.market_confirm_change(uuid,text,uuid,text) to service_role;
