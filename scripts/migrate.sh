#!/usr/bin/env bash
# Apply SQL migrations in order, once each, tracked in public.schema_migrations.
# Usage: DATABASE_URL=postgres://... ./scripts/migrate.sh [--with-auth-stub]
#   --with-auth-stub : LOCAL DEV ONLY (plain Postgres). Creates a minimal auth schema + roles.
#                      Never use on Supabase (it already provides auth.users / auth.uid / roles).
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DATABASE_URL:?set DATABASE_URL}"
PSQL="psql $DATABASE_URL -v ON_ERROR_STOP=1 -q"
if [ "${1:-}" = "--with-auth-stub" ]; then $PSQL -f supabase/local/00_auth_stub.sql; fi
$PSQL -c "create table if not exists public.schema_migrations (name text primary key, applied_at timestamptz not null default now())"
for f in supabase/migrations/*.sql; do
  n=$(basename "$f")
  if [ "$($PSQL -tAc "select 1 from public.schema_migrations where name='$n'")" = "1" ]; then echo "skip  $n"; continue; fi
  echo "apply $n"
  $PSQL -1 -f "$f" -c "insert into public.schema_migrations (name) values ('$n')"
done
echo "migrations complete"
