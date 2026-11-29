#!/usr/bin/env bash
# Local throwaway Postgres for tests (Debian/Ubuntu postgres packages). Not for production.
set -euo pipefail
PGBIN=$(ls -d /usr/lib/postgresql/*/bin | tail -1)
DATA=${PGDATA_DIR:-/tmp/zola_pg}
PORT=${PGPORT:-54329}
if [ ! -d "$DATA" ]; then
  mkdir -p "$DATA"; chown postgres "$DATA" 2>/dev/null || true
  su postgres -c "$PGBIN/initdb -D $DATA -A trust >/dev/null"
fi
su postgres -c "$PGBIN/pg_ctl -D $DATA -o '-p $PORT -k /tmp' -l /tmp/zola_pg.log -w start" || true
