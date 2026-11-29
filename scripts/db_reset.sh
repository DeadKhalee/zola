#!/usr/bin/env bash
# Recreate a local test database and apply stub + all migrations.
set -euo pipefail
DB=${1:-zola_test}; PORT=${PGPORT:-54329}
P="psql -h /tmp -p $PORT -v ON_ERROR_STOP=1 -q"
su postgres -c "$P -d postgres -c 'drop database if exists $DB' -c 'create database $DB'"
su postgres -c "$P -d $DB -f supabase/local/00_auth_stub.sql"
for f in supabase/migrations/*.sql; do su postgres -c "$P -d $DB -f $PWD/$f" || { echo "FAILED: $f"; exit 1; }; done
# test-only login role that inherits the service_role grants (the API does SET ROLE service_role)
su postgres -c "$P -d $DB -c \"do \\$\\$ begin if not exists (select 1 from pg_roles where rolname='zola_api') then create role zola_api login in role service_role; end if; end \\$\\$;\""
su postgres -c "$P -d $DB -c 'grant connect on database $DB to zola_api'"
echo "migrations applied to $DB"
