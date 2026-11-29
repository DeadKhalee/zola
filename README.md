# Zola — International Rewards Platform

Implementation of the *International Rewards Platform — Product and Technical Blueprint*.
Malawi (MWK) is the first candidate market; the platform is country-aware from day one.

> **Core rule enforced in code:** participant rewards are funded **only** by verified, settled advertiser campaign
> budgets. Participants never deposit to earn, and nothing is paid from recruitment or other users' money.
> Memberships are optional products and can never alter earnings, task access or payouts.

## What is in this folder

| Path | What | Status |
|---|---|---|
| `supabase/migrations/` | PostgreSQL schema, append-only double-entry ledger, SQL transaction functions, RLS + grants, seeds | **Tested** (SQL + RLS suites) |
| `api/` | Node.js/Express (TypeScript) API, webhook receiver, outbox **worker**, provider adapter boundary + sandbox provider | **Tested** (17 end-to-end tests incl. concurrency) |
| `admin/` | Next.js staff portal (MFA login, markets, KYC, campaigns, payouts, reconciliation, risk, audit, roles) | **Builds**; not click-tested against live Supabase |
| `mobile/` | Flutter participant app | **Authored, not compiled** (no Flutter SDK in the build sandbox) |
| `docs/` | Architecture, API reference, control traceability, **launch checklist** | |
| `scripts/` | Migrate, dev seed, admin bootstrap, dev token, local test DB helpers | |

## Read this before anything else: it is NOT live-money ready

The software enforces the blueprint's controls, but a real launch also needs things code cannot supply:
signed contracts with licensed payment/KYC providers and real adapters for them, legal approval per country,
an operating legal entity, privacy/AML/sanctions programmes, penetration testing and a production Supabase project.
The only provider included is a **sandbox mock**; the app refuses to start in production with its default secret.
See `docs/LAUNCH_CHECKLIST.md`.

## Quick start (local, plain Postgres, no Supabase)

```bash
docker compose up --build          # db + migrations + dev seed (Malawi approved with SANDBOX provider) + api + worker
curl localhost:4000/v1/markets | head -c 400
node scripts/dev_token.mjs $(uuidgen)       # mint a dev JWT, then call the API with  -H "Authorization: Bearer <token>"
```
### Windows quick start (PowerShell)

Open Docker Desktop and wait for **Engine running**. In PowerShell, change to the folder containing this README, then start an isolated local stack:

```powershell
docker compose -p zola-local up --build
```

In a second PowerShell window, check the API:

```powershell
Invoke-RestMethod http://localhost:4000/v1/markets
```

This starts local Postgres, migrations, the API and worker. It does not connect to or modify your hosted Supabase project; the admin portal and Flutter app are started separately. You can run Docker commands from PowerShell with the project under `Documents`; WSL integration is only needed when running Docker commands from inside a WSL distribution.
The local database is exposed on `localhost:54331` (the host port avoids a Windows-reserved port range).
This plain-Postgres quick start does not include Supabase Auth, so the admin login requires a configured Supabase project.
Set `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` in `admin/.env.local`; for staff API access,
the API database and Auth must use that same Supabase project.

Admin routes require the `user_roles` grant and (outside dev) MFA. For local poking, insert a role row:
`insert into user_roles (auth_user_id, role_code, granted_by, grant_reason) values ('<uuid>','finance_operator','<other-uuid>','dev');`
(both users must exist in `auth.users`; the stub table is plain).

## Production setup (Supabase)

1. Create a Supabase project. Enable **Auth** email verification and **MFA (TOTP)**. Use JWT signing keys (JWKS).
2. Apply migrations: `DATABASE_URL=<direct connection> ./scripts/migrate.sh` (do **not** pass `--with-auth-stub`).
3. Deploy `api` twice from the same image: the web process (`node dist/server.js`) and the **worker** (`node dist/worker/index.js`).
   Env: see `api/.env.example`. `DATABASE_URL` is a server-only connection; the API runs `SET ROLE service_role`.
4. Configure `admin` with `API_BASE_URL`, `NEXT_PUBLIC_SUPABASE_URL`, and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`.
5. Bootstrap the first `super_admin` with `scripts/bootstrap_admin.sql`, enrol MFA, then do everything else in the portal.
6. Replace `providers/mock.ts` usage with real adapters (`api/src/providers/types.ts` is the contract) and configure webhooks.
7. Activate a market **only** through *Admin → Markets* (dual control + compliance & finance confirmations).
8. Build the app: `cd mobile && flutter create . && flutter pub get && flutter analyze && flutter test`, then run with the `--dart-define`s in `mobile/README.md`.

## Tests

```bash
./scripts/pg_local.sh && ./scripts/test_sql.sh      # SQL acceptance + RLS (needs local Postgres packages)
cd api && npm install && npx vitest run              # 17 end-to-end tests (resets the test DB)
```
In CI (`.github/workflows/ci.yml`) both run against a Postgres service container.

## Design decisions worth knowing

- **Money**: integer minor units + ISO currency everywhere; currencies are never summed or mixed.
- **Ledger**: append-only journals/lines enforced by triggers (no update/delete/truncate, lines only in the posting
  transaction, deferred balance check); `post_journal` is idempotent by `event_key` and rejects negative
  participant/advertiser liabilities. Corrections are linked reversals or maker-checker adjustments.
- **Budget safety**: campaign claims serialise on the campaign funds balance row, so concurrent claimants can never
  overspend (proved by the 8-way race test).
- **Funds timing**: funding intents are not spendable; only a verified settlement webhook credits campaign funds.
- **Payouts**: quote (fee/net/timing shown) → one-time confirm → balance moves to *in-flight* → provider. A provider
  timeout is **unknown** (poll before any resend, stable provider idempotency key), never "failed".
- **Compliance gates**: market capability flags, KYC, age, email verification and scoped holds are all evaluated in one SQL
  function (`user_gate_check`) used by every money-moving action.
- **Staff controls**: roles read fresh from the DB per request, MFA enforced, reason mandatory, change + audit record in one
  transaction, hash-chained audit log, dual control for market activation, KYC high-risk, campaign approval, adjustments,
  reconciliation close and refunds.
