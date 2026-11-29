-- Reference data: currencies, legal entity, Malawi market record (NOT approved — requires dual-control workflow)
insert into public.currencies (code, minor_exponent, name) values
  ('MWK',2,'Malawian kwacha'),('USD',2,'US dollar'),('EUR',2,'Euro'),('GBP',2,'Pound sterling'),
  ('ZAR',2,'South African rand'),('ZMW',2,'Zambian kwacha'),('KES',2,'Kenyan shilling'),
  ('TZS',2,'Tanzanian shilling'),('UGX',0,'Ugandan shilling'),('NGN',2,'Nigerian naira'),
  ('GHS',2,'Ghanaian cedi'),('MZN',2,'Mozambican metical')
on conflict (code) do nothing;

insert into public.legal_entities (code, name, country_code)
values ('ZOLA_MW', 'Zola (operating entity — to be confirmed with counsel)', 'MW')
on conflict (code) do nothing;

-- Malawi is the first CANDIDATE market. It starts not_ready with every capability false.
insert into public.country_market_controls (country_code, version, state, payout_currency)
values ('MW', 1, 'not_ready', 'MWK')
on conflict do nothing;
