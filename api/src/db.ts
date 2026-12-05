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
    pool = new Pool({
      connectionString: cfg.DATABASE_URL,
      max: 15,
      idleTimeoutMillis: 30_000,
      connectionTimeoutMillis: 5_000,
      query_timeout: 8_000,
      statement_timeout: 8_000,
      // pg-pool awaits this hook before making the new client available to queries.
      onConnect: async (client) => {
        if (!cfg.DB_SET_ROLE) return;
        const role = '"' + cfg.DB_SET_ROLE.replace(/"/g, '""') + '"';
        try {
          await client.query('set role ' + role);
        } catch (error) {
          console.error(
            'FATAL: cannot SET ROLE',
            cfg.DB_SET_ROLE,
            error instanceof Error ? error.message : String(error),
          );
          throw error;
        }
      },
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

export const q = <R extends QueryResultRow = any>(
  text: string,
  params: any[] = [],
  db: Db = getPool() as any,
): Promise<QueryResult<R>> => db.query(text, params);

export async function tx<T>(fn: (c: PoolClient) => Promise<T>): Promise<T> {
  const client = await getPool().connect();
  try {
    await client.query('begin');
    const result = await fn(client);
    await client.query('commit');
    return result;
  } catch (error) {
    await client.query('rollback').catch(() => undefined);
    throw error;
  } finally {
    client.release();
  }
}