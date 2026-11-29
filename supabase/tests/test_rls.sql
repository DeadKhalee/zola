-- RLS / grant boundary tests (AC-16/17/20). Runs after test_flow.sql data exists.
\set ON_ERROR_STOP on
create or replace function t.as_user(p_user uuid, p_sql text) returns bigint language plpgsql as $$
declare n bigint;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin execute 'select count(*) from (' || p_sql || ') x' into n; exception when others then reset role; raise; end;
  reset role; return n;
end $$;
grant usage on schema t to authenticated;

do $$
declare u1 uuid; u2 uuid; n bigint;
begin
  select user_id into u1 from public.profiles where display_name = 'U1';
  select user_id into u2 from public.profiles where display_name = 'U2';
  -- own rows only
  n := t.as_user(u1, 'select user_id from public.profiles'); if n <> 1 then raise exception 'profiles visible=%', n; end if;
  n := t.as_user(u1, 'select id from public.task_assignments'); if n <> 1 then raise exception 'assignments visible=%', n; end if;
  n := t.as_user(u2, 'select id from public.reward_awards'); if n <> 0 then raise exception 'u2 sees others awards'; end if;
  -- countries + market_public are public
  n := t.as_user(u1, 'select code from public.countries'); if n < 240 then raise exception 'countries=%', n; end if;
  n := t.as_user(u1, $q$select * from public.market_public where country_code='MW' and payout_enabled$q$); if n <> 1 then raise exception 'market_public'; end if;
  -- no access to money / risk / audit / kyc evidence tables
  begin perform t.as_user(u1, 'select id from public.ledger_lines'); raise exception 'ledger readable!';
  exception when insufficient_privilege then null; end;
  begin perform t.as_user(u1, 'select id from public.admin_audit_events'); raise exception 'audit readable!';
  exception when insufficient_privilege then null; end;
  begin perform t.as_user(u1, 'select id from public.kyc_documents'); raise exception 'kyc docs readable!';
  exception when insufficient_privilege then null; end;
  begin perform t.as_user(u1, 'select reviewer_id from public.kyc_cases'); raise exception 'kyc internal column readable!';
  exception when insufficient_privilege then null; end;
  -- clients cannot write protected tables or protected profile columns
  begin execute 'set local role authenticated'; insert into public.reward_awards (id) values (gen_random_uuid()); raise exception 'award insert!';
  exception when insufficient_privilege then null; end;
  reset role;
  begin execute 'set local role authenticated'; perform set_config('request.jwt.claims', json_build_object('sub', u1)::text, true);
    update public.profiles set country_code = 'ZM' where user_id = u1; raise exception 'country update!';
  exception when insufficient_privilege then null; end;
  reset role;
  -- cannot execute privileged functions
  begin execute 'set local role authenticated'; perform public.post_journal('x','x','k','MWK','[]'::jsonb,'user',null,'x','x'); raise exception 'post_journal callable!';
  exception when insufficient_privilege then null; end;
  reset role;
  raise notice 'ALL RLS TESTS PASSED';
end $$;
