-- Make the audit hash independent of session TimeZone, and add a verifier for the chain.
create or replace function public.audit_ts(p timestamptz) returns text
language sql immutable as $$ select to_char(p at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US') $$;

create or replace function public.audit_write(
  p_actor uuid, p_role text, p_action text, p_resource_type text, p_resource_id text,
  p_before jsonb, p_after jsonb, p_reason text, p_approval text, p_request_id text, p_ip_hash text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_prev text; v_id uuid := gen_random_uuid(); v_bh text; v_ah text; v_hash text; v_now timestamptz := clock_timestamp();
begin
  perform pg_advisory_xact_lock(hashtext('zola_audit_chain'));
  select row_hash into v_prev from public.admin_audit_events order by seq desc limit 1;
  v_bh := case when p_before is null then null else encode(digest(p_before::text, 'sha256'), 'hex') end;
  v_ah := case when p_after is null then null else encode(digest(p_after::text, 'sha256'), 'hex') end;
  v_hash := encode(digest(concat_ws('|', coalesce(v_prev,''), v_id, coalesce(p_actor::text,''), coalesce(p_role,''),
      p_action, p_resource_type, coalesce(p_resource_id,''), coalesce(v_bh,''), coalesce(v_ah,''),
      coalesce(p_reason,''), coalesce(p_approval,''), coalesce(p_request_id,''), public.audit_ts(v_now)), 'sha256'), 'hex');
  insert into public.admin_audit_events (id, actor_user_id, actor_role, action, resource_type, resource_id,
      before_hash, after_hash, reason_code, approval_ref, request_id, ip_hash, previous_hash, row_hash, created_at)
  values (v_id, p_actor, p_role, p_action, p_resource_type, p_resource_id, v_bh, v_ah, p_reason, p_approval,
      p_request_id, p_ip_hash, v_prev, v_hash, v_now);
  return v_id;
end $$;

-- Returns rows that fail verification (empty = chain intact). Rows written before this migration are skipped.
create or replace function public.audit_verify_chain() returns table(seq bigint, id uuid, problem text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r record; v_prev text := null; v_calc text;
begin
  for r in select * from public.admin_audit_events order by seq loop
    if r.previous_hash is distinct from v_prev then seq := r.seq; id := r.id; problem := 'broken_link'; return next; end if;
    v_calc := encode(digest(concat_ws('|', coalesce(r.previous_hash,''), r.id, coalesce(r.actor_user_id::text,''), coalesce(r.actor_role,''),
      r.action, r.resource_type, coalesce(r.resource_id,''), coalesce(r.before_hash,''), coalesce(r.after_hash,''),
      coalesce(r.reason_code,''), coalesce(r.approval_ref,''), coalesce(r.request_id,''), public.audit_ts(r.created_at)), 'sha256'), 'hex');
    if v_calc <> r.row_hash then seq := r.seq; id := r.id; problem := 'hash_mismatch'; return next; end if;
    v_prev := r.row_hash;
  end loop;
end $$;
revoke all on function public.audit_verify_chain() from public, anon, authenticated;
grant execute on function public.audit_verify_chain() to service_role;
grant execute on function public.audit_ts(timestamptz) to service_role;
