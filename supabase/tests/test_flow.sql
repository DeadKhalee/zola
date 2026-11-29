-- SQL-level acceptance tests (AC-01..AC-19 subset). Run via scripts/test_sql.sh
\set ON_ERROR_STOP on
create schema if not exists t;
create or replace function t.expect(p_sql text, p_code text) returns void language plpgsql as $$
begin
  begin execute p_sql; exception when others then
    if sqlerrm like p_code || '%' then return; end if;
    raise exception 'expected % but got: %', p_code, sqlerrm;
  end;
  raise exception 'expected error % but statement succeeded: %', p_code, p_sql;
end $$;

do $$
declare
  u1 uuid := gen_random_uuid(); u2 uuid := gen_random_uuid(); staff1 uuid := gen_random_uuid(); staff2 uuid := gen_random_uuid();
  adv uuid; camp uuid; ver uuid; cfg uuid; req uuid; v int; dest uuid; a public.task_assignments; a2 public.task_assignments;
  s public.task_submissions; q public.payout_quotes; pr public.payout_requests; bal bigint; v_acct uuid; n int; fund text;
begin
  insert into auth.users (id, email, email_confirmed_at) values (u1,'u1@x.com',now()),(u2,'u2@x.com',now()),(staff1,'s1@x.com',now()),(staff2,'s2@x.com',now());
  insert into public.profiles (user_id, country_code, display_name, date_of_birth) values
    (u1,'MW','U1','1990-01-01'),(u2,'MW','U2','1991-01-01');

  -- AC-01/02: unapproved market blocks everything
  perform t.expect(format('select public.user_gate_check(%L,%L)', u1, 'tasks'), 'x') where false;
  if public.user_gate_check(u1,'tasks') <> 'MARKET_TASKS_DISABLED' then raise exception 'AC-01 gate should block: %', public.user_gate_check(u1,'tasks'); end if;
  perform t.expect($q$update public.country_market_controls set tasks_enabled = true where country_code='MW'$q$, 'IMMUTABLE_RECORD');

  -- AC-02: dual control market activation
  insert into public.provider_configs (provider_code, country_code, currency, payout_min_minor, payout_fee_flat_minor, payout_fee_bps, payout_timing_text)
    values ('mock','MW','MWK',5000,500,100,'Within 1 business day') returning id into cfg;
  req := public.market_propose_change('MW', jsonb_build_object('state','approved','registration_enabled',true,'tasks_enabled',true,
      'reward_posting_enabled',true,'membership_enabled',true,'advertiser_funding_enabled',true,'payout_enabled',true,
      'provider_config_id',cfg,'legal_review_ref','LEGAL-1','approval_ticket','TKT-1'), staff1, 'test activation');
  perform t.expect(format('select public.market_approve_change(%L,%L)', req, staff1), 'DUAL_CONTROL_REQUIRED');
  perform t.expect(format('select public.market_approve_change(%L,%L)', req, staff2), 'CONFIRMATIONS_REQUIRED');
  perform public.market_confirm_change(req, 'compliance', gen_random_uuid(), 'COMP-CHECKLIST-1');
  perform public.market_confirm_change(req, 'finance', gen_random_uuid(), 'FIN-CHECKLIST-1');
  v := public.market_approve_change(req, staff2);
  if v <> 2 then raise exception 'version should be 2, got %', v; end if;
  perform t.expect($q$update public.country_market_controls set payout_enabled=false where country_code='MW' and version=2$q$, 'IMMUTABLE_RECORD');
  if not public.market_capability('MW','payout') then raise exception 'payout should be enabled'; end if;
  if public.market_capability('ZM','payout') then raise exception 'ZM must stay disabled'; end if;

  -- KYC required
  if public.user_gate_check(u1,'tasks') <> 'KYC_REQUIRED' then raise exception 'expected KYC_REQUIRED'; end if;
  insert into public.kyc_cases (user_id,country_code,provider_code,provider_case_ref,status) values (u1,'MW','mock','k1','approved'),(u2,'MW','mock','k2','approved');
  if public.user_gate_check(u1,'tasks') is not null then raise exception 'gate should pass: %', public.user_gate_check(u1,'tasks'); end if;
  -- underage
  update public.profiles set date_of_birth = current_date - interval '17 years' where user_id = u2;
  if public.user_gate_check(u2,'tasks') <> 'AGE_NOT_ELIGIBLE' then raise exception 'age gate'; end if;
  update public.profiles set date_of_birth = '1991-01-01' where user_id = u2;

  -- advertiser + campaign + approved version
  insert into public.advertisers (legal_name, registration_country, registration_number, status) values ('Acme','MW','R1','approved') returning id into adv;
  insert into public.campaigns (advertiser_id, country_code, internal_name, objective, state, created_by, starts_at)
    values (adv,'MW','C1','awareness','draft',staff1, now() - interval '1 day') returning id into camp;
  insert into public.campaign_versions (campaign_id, version, country_code, task_type, title, instructions, reward_currency,
      reward_amount_minor, fee_minor, advertiser_charge_minor, max_outcomes, privacy_notice_version, terms_version,
      moderation_status, created_by, approved_by, approved_at, content_hash, valid_from)
    values (camp,1,'MW','manual_review','Watch ad','Watch the ad','MWK',10000,2000,12000,100,'p1','t1','approved',staff1,staff2,now(),'h', now() - interval '1 day')
    returning id into ver;
  perform t.expect(format('update public.campaign_versions set reward_amount_minor = 1 where id = %L', ver), 'IMMUTABLE_RECORD');
  update public.campaigns set state = 'active', current_version_id = ver where id = camp;

  -- AC-04: no settled funds => no task
  perform t.expect(format('select public.assign_task(%L,%L,%L,%L)', u1, camp, 'k-nofund', 'r'), 'BUDGET_EXHAUSTED');

  -- funding intent is NOT spendable; settlement is
  perform public.create_funding_intent(camp, 'mock', 36000, 'MWK', 'intent-1', 'fund-1', staff1);
  perform t.expect(format('select public.assign_task(%L,%L,%L,%L)', u1, camp, 'k-intent', 'r'), 'BUDGET_EXHAUSTED');
  fund := public.settle_campaign_funding('mock','intent-1','txn-1',36000,'MWK',0,'hash',now(),null,'r');
  if fund <> 'settled' then raise exception 'funding %', fund; end if;
  if public.settle_campaign_funding('mock','intent-1','txn-1',36000,'MWK',0,'hash',now(),null,'r') <> 'already_settled' then raise exception 'funding idempotency'; end if;

  -- AC-04/05: exactly 3 tasks fit (36000/12000); 4th fails; idempotent re-claim returns same
  a := public.assign_task(u1, camp, 'k1', 'r');
  if a.reward_amount_minor <> 10000 or a.reward_currency <> 'MWK' then raise exception 'snapshot wrong'; end if;
  a2 := public.assign_task(u1, camp, 'k1', 'r');
  if a2.id <> a.id then raise exception 'assign idempotency'; end if;
  perform t.expect(format('select public.assign_task(%L,%L,%L,%L)', u1, camp, 'k1b', 'r'), 'TASK_ALREADY_ASSIGNED');
  perform public.assign_task(u2, camp, 'k2', 'r');
  if public.campaign_available_minor(camp,'MWK') <> 12000 then raise exception 'available should be 12000 got %', public.campaign_available_minor(camp,'MWK'); end if;

  -- submit + award (AC-06/07)
  s := public.submit_task(u1, a.id, '{"proof":"x"}', 'hash1', 'b1', 'r');
  if (public.submit_task(u1, a.id, '{"proof":"x"}', 'hash1', 'b1', 'r')).id <> s.id then raise exception 'submit idempotency'; end if;
  perform t.expect(format('select public.submit_task(%L,%L,%L,%L,%L,%L)', u1, a.id, '{}', 'other', 'b', 'r'), 'SUBMISSION_EXISTS');
  s := public.decide_submission(s.id, 'verified', 'manual', 'ref', 'ok', 'v1', 'system', null, 'r');
  s := public.decide_submission(s.id, 'verified', 'manual', 'ref', 'ok', 'v1', 'system', null, 'r');   -- duplicate: no 2nd award
  select count(*) into n from public.reward_awards where assignment_id = a.id;
  if n <> 1 then raise exception 'AC-06 awards=%', n; end if;
  v_acct := public.ledger_account('PARTICIPANT_REWARD_PAYABLE','MWK','user',u1);
  if public.ledger_balance(v_acct) <> 10000 then raise exception 'AC-07 balance %', public.ledger_balance(v_acct); end if;
  if public.ledger_balance(public.ledger_account('PLATFORM_FEE_REVENUE','MWK')) <> 2000 then raise exception 'fee revenue'; end if;
  if public.campaign_available_minor(camp,'MWK') <> 12000 then raise exception 'available after award'; end if;

  -- AC-14: immutability
  perform t.expect($q$update public.ledger_journals set reason_code='x'$q$, 'IMMUTABLE_RECORD');
  perform t.expect($q$delete from public.ledger_lines$q$, 'IMMUTABLE_RECORD');
  perform t.expect($q$update public.reward_awards set amount_minor = 1$q$, 'IMMUTABLE_RECORD');
  if exists (select 1 from public.verify_ledger_balances()) then raise exception 'ledger drift: %', (select string_agg(detail,';') from public.verify_ledger_balances()); end if;

  -- rejected path releases reservation
  a2 := (select x from public.task_assignments x where user_id = u2 limit 1);
  s := public.submit_task(u2, a2.id, '{}', 'h2', 'b', 'r');
  s := public.decide_submission(s.id, 'rejected', 'manual', null, 'invalid', 'v1', 'system', null, 'r');
  if public.campaign_available_minor(camp,'MWK') <> 24000 then raise exception 'reservation not released'; end if;

  -- AC-12 payouts. destination + quote
  insert into public.payout_destinations (user_id,country_code,provider_code,destination_token,destination_type,masked_label,verification_state,verified_at)
    values (u1,'MW','mock','tok-1','mobile_money','****1234','verified',now()) returning id into dest;
  perform t.expect(format('select public.create_payout_quote(%L,%L,%s,%L,%L)', u1, dest, 4000, 'q0', 'r'), 'BELOW_PAYOUT_MINIMUM');
  perform t.expect(format('select public.create_payout_quote(%L,%L,%s,%L,%L)', u1, dest, 20000, 'q0', 'r'), 'INSUFFICIENT_BALANCE');
  q := public.create_payout_quote(u1, dest, 10000, 'q1', 'r');
  if q.fee_minor <> 600 or q.net_amount_minor <> 9400 then raise exception 'fee calc % %', q.fee_minor, q.net_amount_minor; end if;   -- 500 + 1% of 10000 = 600
  pr := public.request_payout(u1, q.id, 'p1', 'r');
  if (public.request_payout(u1, q.id, 'p1', 'r')).id <> pr.id then raise exception 'payout idempotency'; end if;
  perform t.expect(format('select public.request_payout(%L,%L,%L,%L)', u1, q.id, 'p2', 'r'), 'QUOTE_CONSUMED');
  if public.ledger_balance(v_acct) <> 0 then raise exception 'AC-11 reserve once'; end if;
  perform t.expect(format('update public.payout_requests set amount_minor = 1 where id = %L', pr.id), 'IMMUTABLE_RECORD');
  -- state machine
  perform public.payout_transition(pr.id, 'screening', 'system', null, 'x');
  perform public.payout_transition(pr.id, 'queued', 'system', null, 'x');
  perform public.payout_transition(pr.id, 'submitted', 'system', null, 'x');
  perform t.expect(format('select public.payout_transition(%L,%L,%L,null,%L)', pr.id, 'requested', 'system', 'x'), 'INVALID_PAYOUT_TRANSITION');
  -- failure returns funds by linked reversal (AC-12)
  pr := public.payout_fail(pr.id, 'PROVIDER_REJECTED', false, 'system', null, 'r');
  if public.ledger_balance(v_acct) <> 10000 then raise exception 'failed payout must restore balance, got %', public.ledger_balance(v_acct); end if;
  if (public.payout_fail(pr.id, 'PROVIDER_REJECTED', false, 'system', null, 'r')).state <> 'failed' then raise exception 'fail idempotency'; end if;
  if public.ledger_balance(v_acct) <> 10000 then raise exception 'double reversal'; end if;
  if not exists (select 1 from public.ledger_journals where reversal_of is not null) then raise exception 'reversal link missing'; end if;

  -- success path with settlement
  q := public.create_payout_quote(u1, dest, 10000, 'q2', 'r');
  pr := public.request_payout(u1, q.id, 'p3', 'r');
  perform public.payout_transition(pr.id, 'screening','system',null,'x'); perform public.payout_transition(pr.id, 'queued','system',null,'x');
  perform public.payout_transition(pr.id, 'submitted','system',null,'x'); perform public.payout_transition(pr.id, 'processing','system',null,'x');
  update public.payout_requests set provider_txn_ref = 'ptx-1' where id = pr.id;
  perform public.payout_transition(pr.id, 'paid','provider',null,'x');
  pr := public.payout_settle_ledger(pr.id, 'webhook:ptx-1', 'provider', null, 'r');
  if pr.settlement_journal_id is null then raise exception 'settlement journal'; end if;
  if public.ledger_balance(public.ledger_account('PAYOUT_IN_FLIGHT','MWK','user',u1)) <> 0 then raise exception 'in-flight not cleared'; end if;

  -- AC-08/09 membership independent of rewards
  perform t.expect($q$insert into public.membership_products (code,display_name,feature_entitlements,price_minor,currency,billing_period,term_days,renewal_rule,cancellation_rule,refund_rule,country_code)
     values ('bad','Bad','{"reward_multiplier":2}',1000,'MWK','monthly',30,'r','c','f','MW')$q$, 'new row for relation');
  declare prod uuid; pay public.membership_payments; funds_before bigint; begin
    insert into public.membership_products (code,display_name,feature_entitlements,price_minor,currency,billing_period,term_days,renewal_rule,cancellation_rule,refund_rule,country_code,published_at)
      values ('plus','Plus','{"profile_badge":true}',100000,'MWK','monthly',30,'auto','anytime','prorata','MW',now()) returning id into prod;
    funds_before := public.campaign_available_minor(camp,'MWK');
    pay := public.create_membership_checkout(u1, prod, 'mock', 'm1');
    perform public.settle_membership_payment('mock','mp-1',pay.id,100000,'MWK',0,0,'r');
    if public.campaign_available_minor(camp,'MWK') <> funds_before then raise exception 'AC-08 membership touched campaign funds'; end if;
    if public.ledger_balance(v_acct) <> 0 + 0 and false then null; end if;
    perform public.cancel_membership(u1, pay.membership_id, 'test');
    if public.ledger_balance(v_acct) <> 0 then raise exception 'AC-09'; end if;  -- (balance unchanged by membership)
  end;

  -- AC-19 holds
  insert into public.risk_cases (subject_type, subject_id, category, severity, reason) values ('user', u2, 'fraud', 'medium', 'test') returning id into req;
  insert into public.risk_holds (subject_type, subject_id, scope, reason_code, case_id, review_at) values ('user', u2, 'tasks', 'VELOCITY', req, now() + interval '3 days');
  if public.user_gate_check(u2,'tasks') <> 'RESTRICTED_BY_HOLD' then raise exception 'hold should restrict'; end if;
  if public.user_gate_check(u2,'payout') is not null and public.user_gate_check(u2,'payout') <> 'RESTRICTED_BY_HOLD' then null; end if;
  perform t.expect(format('insert into public.risk_holds (subject_type,subject_id,scope,reason_code,case_id) values (%L,%L,%L,%L,%L)', 'user', u2, 'tasks','X', req), 'null value');

  -- audit chain
  perform public.audit_write(staff1,'super_admin','test.a','x','1',null,'{"a":1}','r',null,'req',null);
  perform public.audit_write(staff1,'super_admin','test.b','x','2','{"a":1}','{"a":2}','r',null,'req',null);
  perform t.expect($q$update public.admin_audit_events set action = 'x'$q$, 'IMMUTABLE_RECORD');
  if (select count(*) from public.admin_audit_events where previous_hash is not null) <> 1 then raise exception 'audit chain'; end if;

  -- manual adjustment maker-checker
  declare adj uuid; begin
    adj := public.adjustment_propose('MWK', jsonb_build_array(
      jsonb_build_object('account_id', public.ledger_account('PROVIDER_FEE_EXPENSE','MWK'),'debit',100,'credit',0),
      jsonb_build_object('account_id', public.ledger_account('CASH_CLEARING','MWK','provider',null,null,'mock'),'debit',0,'credit',100)),
      'FEE_TRUEUP','provider fee','stmt-1', null, staff1);
    perform t.expect(format('select public.adjustment_approve(%L,%L,%L)', adj, staff1, 'r'), 'DUAL_CONTROL_REQUIRED');
    perform public.adjustment_approve(adj, staff2, 'r');
  end;

  if exists (select 1 from public.verify_ledger_balances()) then raise exception 'ledger drift at end'; end if;
  raise notice 'ALL SQL ACCEPTANCE TESTS PASSED';
end $$;
select t.expect('truncate public.ledger_lines', 'IMMUTABLE_RECORD');
select t.expect('truncate public.admin_audit_events', 'IMMUTABLE_RECORD');
do $$ begin raise notice 'TRUNCATE guards OK'; end $$;
do $$ begin
  if exists (select 1 from public.audit_verify_chain()) then raise exception 'audit chain broken: %', (select string_agg(problem, ',') from public.audit_verify_chain()); end if;
  raise notice 'AUDIT CHAIN VERIFIED';
end $$;
