#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/db_reset.sh zola_test >/dev/null
chmod a+r supabase/tests/*.sql
su postgres -c "psql -h /tmp -p ${PGPORT:-54329} -d zola_test -v ON_ERROR_STOP=1 -q -f $PWD/supabase/tests/test_flow.sql"
  su postgres -c "psql -h /tmp -p ${PGPORT:-54329} -d zola_test -v ON_ERROR_STOP=1 -q -f $PWD/supabase/tests/test_rls.sql"
