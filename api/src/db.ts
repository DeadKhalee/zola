import { Pool, PoolClient, QueryResult, QueryResultRow, types } from 'pg';
import { config } from './config';

// bigint minor units -> JS number (safe up to 9e15 minor units); numeric stays string.
types.setTypeParser(20, (v) => {
  const n = Number(v);
  if (!Number.isSafeInteger(n)) throw new Error('bigint out of safe integer range');
  return n;
});

let pool: Pool | undefined;

export function getPool(): Pool {
  if (!pool) {
    const cfg = config();
    pool = new Pool({ connectionString: cfg.DATABASE_URL, max: 15, idleTimeoutMillis: 30_000 });
    pool.on('connect', (client) => {
      // Run as the Supabase service role: bypasses RLS, ledger tables read-only; writes via DEFINER functions.
      if (cfg.DB_SET_ROLE) {
        const role = '"' + cfg.DB_SET_ROLE.replace(/"/g, '""') + '"';
        // Fail closed: if the role cannot be assumed, kill the connection rather than run with broader rights.
        client.query(`set role ${role}`).catch((e) => {
          console.error('FATAL: cannot SET ROLE', cfg.DB_SET_ROLE, e.message);
          (client as any).end().catch(() => undefined);
        });
      }
    });
    pool.on('error', (e) => console.error('pg pool error', e.message));
  }
  return pool;
}

export async function closePool() {
  await pool?.end();
  pool = undefined;
}

export type Db = Pick<PoolClient, 'query'>;

export const q = <R extends QueryResultRow = any>(text: string, params: any[] = [], db: Db = getPool() as any): Promise<QueryResult<R>> =>
  db.query(text, params);

export async function tx<T>(fn: (c: PoolClient) => Promise<T>): Promise<T> {
  const c = await getPool().connect();
  try {
    await c.query('begin');
    const r = await fn(c);
    await c.query('commit');
    return r;
  } catch (e) {
    await c.query('rollback').catch(() => undefined);
    throw e;
  } finally {
    c.release();
  }
}
