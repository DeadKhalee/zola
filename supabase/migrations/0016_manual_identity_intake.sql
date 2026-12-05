-- Manual identity intake stores user-entered details without document images.
-- Government ID numbers are encrypted by the API before they reach this table.
create table public.kyc_identity_intake (
  case_id uuid primary key references public.kyc_cases(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  country_code char(2) not null references public.countries(code),
  address_line1 text not null check (length(address_line1) between 3 and 160),
  address_line2 text check (address_line2 is null or length(address_line2) <= 160),
  city text not null check (length(city) between 2 and 80),
  region text not null check (length(region) between 2 and 80),
  postal_code text check (postal_code is null or length(postal_code) <= 24),
  phone_e164 text not null check (phone_e164 ~ '^\+[1-9][0-9]{6,14}$'),
  document_type text not null check (document_type in ('national_id','passport')),
  document_number_ciphertext text,
  document_number_iv text,
  document_number_auth_tag text,
  document_number_last4 text,
  document_number_fingerprint char(64),
  submitted_at timestamptz not null default now(),
  check (
    (document_number_ciphertext is null and document_number_iv is null and
     document_number_auth_tag is null and document_number_last4 is null and
     document_number_fingerprint is null)
    or
    (document_number_ciphertext is not null and document_number_iv is not null and
     document_number_auth_tag is not null and document_number_last4 is not null and
     document_number_fingerprint is not null)
  )
);

create index kyc_identity_intake_user_idx on public.kyc_identity_intake (user_id, submitted_at desc);
alter table public.kyc_identity_intake enable row level security;
revoke all on public.kyc_identity_intake from anon, authenticated;
grant select, insert, update, delete on public.kyc_identity_intake to service_role;