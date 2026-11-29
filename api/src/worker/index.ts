import { closePool, q } from '../db';
import { processOutbox } from '../services/outbox';

let stopping = false;
let lastDaily = 0;

async function tick() {
  const { ok, failed } = await processOutbox(25);
  const expired = (await q(`select expire_stale_assignments(500) n`)).rows[0].n;
  if (expired) console.log(JSON.stringify({ level: 'info', msg: 'expired assignments released', n: expired }));
  if (Date.now() - lastDaily > 3_600_000) {                // hourly housekeeping
    lastDaily = Date.now();
    const rec = (await q(`select recognize_membership_revenue() n`)).rows[0].n;
    await q(`delete from idempotency_keys where expires_at < now()`);
    const drift = (await q(`select * from verify_ledger_balances()`)).rows;
    if (drift.length) console.error(JSON.stringify({ level: 'alert', msg: 'LEDGER INVARIANT FAILURE', drift }));  // suspension trigger (13.2)
    const overdue = (await q(`select count(*)::int n from risk_holds where released_at is null and review_at < now()`)).rows[0].n;
    if (overdue) console.warn(JSON.stringify({ level: 'warn', msg: 'holds past review date', n: overdue }));
    console.log(JSON.stringify({ level: 'info', msg: 'housekeeping', membership_recognitions: rec }));
  }
  return ok + failed;
}

async function main() {
  console.log(JSON.stringify({ level: 'info', msg: 'worker started' }));
  for (const s of ['SIGINT', 'SIGTERM'] as const) process.on(s, () => { stopping = true; });
  while (!stopping) {
    try {
      const n = await tick();
      if (!n) await new Promise((r) => setTimeout(r, 2000));
    } catch (e: any) {
      console.error(JSON.stringify({ level: 'error', msg: 'worker tick failed', err: String(e.message) }));
      await new Promise((r) => setTimeout(r, 5000));
    }
  }
  await closePool();
}

if (require.main === module) void main();
