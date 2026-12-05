-- Make pgcrypto functions available to the SECURITY DEFINER audit routines.
-- Supabase commonly installs pgcrypto in the extensions schema; some local databases
-- already have it in public. Detect its actual schema and add it explicitly.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

do $$
declare
  v_crypto_schema text;
begin
  select n.nspname
    into v_crypto_schema
  from pg_extension e
  join pg_namespace n on n.oid = e.extnamespace
  where e.extname = 'pgcrypto';

  if v_crypto_schema is null then
    raise exception 'pgcrypto is not installed; audit functions were not updated';
  end if;

  execute format(
    'alter function public.audit_write(uuid, text, text, text, text, jsonb, jsonb, text, text, text, text) set search_path = public, %I, pg_temp',
    v_crypto_schema
  );

  if to_regprocedure('public.audit_verify_chain()') is not null then
    execute format(
      'alter function public.audit_verify_chain() set search_path = public, %I, pg_temp',
      v_crypto_schema
    );
  end if;
end
$$;
