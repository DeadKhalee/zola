-- DEVELOPMENT ONLY. Approves the Malawi market with the SANDBOX 'mock' provider so you can click through the flows locally.
-- In any real environment, market activation goes through the dual-controlled admin workflow with legal/compliance evidence.
insert into public.provider_configs (provider_code, country_code, currency, payout_min_minor, payout_fee_flat_minor, payout_fee_bps, payout_timing_text, settle_on_webhook, evidence_ref)
values ('mock','MW','MWK',7500000,50000,100,'Usually within 1 business day (sandbox)', true, 'DEV-ONLY')
on conflict do nothing;
update public.country_market_controls set effective_to = now() where country_code='MW' and effective_to is null;
insert into public.country_market_controls (country_code, version, state, registration_enabled, tasks_enabled, reward_posting_enabled,
  membership_enabled, advertiser_funding_enabled, payout_enabled, payout_currency, provider_config_id, legal_review_ref, approval_ticket,
  reviewed_at, approved_by, proposed_by)
select 'MW', coalesce((select max(version) from public.country_market_controls where country_code='MW'),0)+1, 'approved', true,true,true,true,true,true,'MWK',
  (select id from public.provider_configs where provider_code='mock' and country_code='MW'), 'DEV-ONLY','DEV-ONLY', now(),
  '00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000a2';
update public.provider_configs set payout_min_minor = 7500000 where provider_code='mock' and country_code='MW' and currency='MWK' and evidence_ref='DEV-ONLY';



-- DEVELOPMENT ONLY. Local Malawi sandbox membership catalog for the app preview.
-- One-time plans grant only a daily task acceptance cap; they do not fund or guarantee rewards.
insert into public.membership_products
  (code, version, display_name, feature_entitlements, price_minor, currency, billing_period, term_days,
   renewal_rule, cancellation_rule, refund_rule, country_code, published_at)
values
  ('starter', 1, 'Starter', '{"daily_task_limit":5,"summary":"Access up to 5 accepted campaign tasks per day, when funded campaigns are available."}'::jsonb,
   10000000, 'MWK', 'one_time', 30, 'No automatic renewal.', 'Access continues until the 30-day term ends.', 'Refunds follow the applicable provider and local consumer rules.', 'MW', now()),
  ('bronze', 1, 'Bronze', '{"daily_task_limit":7,"summary":"Access up to 7 accepted campaign tasks per day, when funded campaigns are available."}'::jsonb,
   25000000, 'MWK', 'one_time', 30, 'No automatic renewal.', 'Access continues until the 30-day term ends.', 'Refunds follow the applicable provider and local consumer rules.', 'MW', now()),
  ('silver', 1, 'Silver', '{"daily_task_limit":9,"summary":"Access up to 9 accepted campaign tasks per day, when funded campaigns are available."}'::jsonb,
   50000000, 'MWK', 'one_time', 30, 'No automatic renewal.', 'Access continues until the 30-day term ends.', 'Refunds follow the applicable provider and local consumer rules.', 'MW', now()),
  ('gold', 1, 'Gold', '{"daily_task_limit":12,"summary":"Access up to 12 accepted campaign tasks per day, when funded campaigns are available."}'::jsonb,
   100000000, 'MWK', 'one_time', 30, 'No automatic renewal.', 'Access continues until the 30-day term ends.', 'Refunds follow the applicable provider and local consumer rules.', 'MW', now()),
  ('platinum', 1, 'Platinum', '{"daily_task_limit":15,"summary":"Access up to 15 accepted campaign tasks per day, when funded campaigns are available."}'::jsonb,
   250000000, 'MWK', 'one_time', 30, 'No automatic renewal.', 'Access continues until the 30-day term ends.', 'Refunds follow the applicable provider and local consumer rules.', 'MW', now()),
  ('diamond', 1, 'Diamond', '{"daily_task_limit":20,"summary":"Access up to 20 accepted campaign tasks per day, when funded campaigns are available."}'::jsonb,
   500000000, 'MWK', 'one_time', 30, 'No automatic renewal.', 'Access continues until the 30-day term ends.', 'Refunds follow the applicable provider and local consumer rules.', 'MW', now()),
  ('deluxe', 1, 'Deluxe', '{"daily_task_limit":25,"summary":"Access up to 25 accepted campaign tasks per day, when funded campaigns are available."}'::jsonb,
   1000000000, 'MWK', 'one_time', 30, 'No automatic renewal.', 'Access continues until the 30-day term ends.', 'Refunds follow the applicable provider and local consumer rules.', 'MW', now())
on conflict (code, version) do nothing;


-- DEVELOPMENT ONLY. Enables a local sandbox preview of one-time referral commissions.
-- Production migrations do not create an active referral program; launch requires genuine legal approval.
insert into public.referral_programs
  (country_code, currency, version, state, commission_bps, reward_basis, legal_review_ref, approval_ticket,
   reviewed_at, approved_by, proposed_by)
values
  ('MW','MWK',1,'active',2500,'first_settled_membership_payment','DEV-ONLY','DEV-ONLY',now(),
   '00000000-0000-0000-0000-0000000000a1','00000000-0000-0000-0000-0000000000a2')
on conflict (country_code, currency, version) do nothing;
