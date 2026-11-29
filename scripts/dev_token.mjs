// Mint a DEV access token (HS256) for local API testing without Supabase.  node scripts/dev_token.mjs <user-uuid> [aal1|aal2]
import { SignJWT } from '../api/node_modules/jose/dist/node/esm/index.js';
const [sub, aal = 'aal2'] = process.argv.slice(2);
if (!sub) { console.error('usage: node scripts/dev_token.mjs <user-uuid> [aal1|aal2]'); process.exit(1); }
const secret = new TextEncoder().encode(process.env.SUPABASE_JWT_SECRET ?? 'dev-secret-dev-secret-dev-secret-123456');
console.log(await new SignJWT({ role: 'authenticated', aal, email: `${sub}@dev.local` })
  .setProtectedHeader({ alg: 'HS256' }).setSubject(sub).setAudience('authenticated').setExpirationTime('8h').sign(secret));
