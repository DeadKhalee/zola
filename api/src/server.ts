import { createApp } from './app';
import { config } from './config';
import { closePool } from './db';

const cfg = config();
const server = createApp().listen(cfg.PORT, () => console.log(JSON.stringify({ level: 'info', msg: `zola-api listening on ${cfg.PORT}` })));
for (const s of ['SIGINT', 'SIGTERM'] as const) {
  process.on(s, () => server.close(async () => { await closePool(); process.exit(0); }));
}
