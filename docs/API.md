# API reference (v1)

Base: `/v1`. Auth: `Authorization: Bearer <Supabase access token>`. Mutations that move money or create obligations require an
`Idempotency-Key` header (8–128 chars; same key + same body replays the original response; same key + different body → 422).
Success: `{ "data": …, "meta": { "request_id" } }`. Error: `{ "error": { "code", "message", "retryable", "request_id" } }`.
Money is `{ "amount_minor": <int>, "currency": "MWK" }`.

## Public
`GET /markets` · `GET /memberships?market=MW` · `GET /healthz` · `GET /readyz` · `POST /webhooks/:provider` (signed)

## Participant (auth)
| Method & path | Notes |
|---|---|
| `POST /onboarding/profile` | country (must be registration-enabled), legal names, DOB (18+), consents |
| `GET /me` · `GET /me/eligibility` | server-computed gates with safe next steps |
| `POST /identity/sessions` | start provider KYC |
| `GET/POST /me/payout-destinations` | provider-tokenised; no raw credentials stored |
| `GET /campaigns?market=MW` | only funded, approved, in-market, not-yet-done tasks |
| `POST /tasks/:campaignId/assign` 🔑 | reserves budget atomically; snapshots the disclosed terms |
| `POST /tasks/:assignmentId/submission` 🔑 | evidence → verification |
| `GET /me/tasks` · `GET /me/rewards` · `GET /me/rewards/ledger` | ledger-derived |
| `POST /payouts/quote` 🔑 → `POST /payouts` 🔑 | fee/net/timing before confirm; quote single-use, 10 min |
| `GET /payouts/:id` · `GET /me/payouts` · `POST /payouts/:id/cancel` | cancel only before provider acceptance |
| `POST /memberships/checkout` 🔑 · `POST /memberships/:id/cancel` · `GET /me/memberships` | entitlements only after settled payment |
| `POST /support/cases` · `POST /me/data-requests` · `GET /me/data-export` | export / correction / deletion requests |

## Advertiser (auth + membership of that advertiser; other tenants return 404)
`POST /advertisers` · `GET /advertisers/me` · `POST /advertisers/:id/campaigns` · `POST /campaigns/:id/versions` ·
`POST /campaigns/:id/versions/:vid/submit` · `POST /campaigns/:id/funding-intents` 🔑 · `GET /campaigns/:id/report` (aggregates only)

## Staff (`/admin/*`, role from DB, MFA aal2, reason mandatory on mutations, audited in the same transaction)
Markets: `GET /markets`, `POST /markets/:code/changes`, `POST /market-changes/:id/confirm|approve`, `GET /market-changes`, `POST /provider-configs`
KYC: `GET /kyc/cases[/:id]`, `POST /kyc/cases/:id/decision` · Advertisers/campaigns: `GET /advertisers`, `POST /advertisers/:id/decision`,
`GET /campaign-versions`, `POST /campaign-versions/:id/review`, `POST /campaigns/:id/publish|pause` · Submissions: `GET /submissions[/:id]`, `POST /submissions/:id/decision`
Payouts/risk: `GET /payouts`, `POST /payouts/:id/release-hold|cancel`, `GET|POST /risk/cases`, `POST /risk/holds`, `POST /risk/holds/:id/release`
Finance: `POST /adjustments`, `POST /adjustments/:id/approve`, `POST /refunds`, `…/approve`, `…/settle`, `POST /fx-trades`,
`POST /reconciliation/runs`, `…/runs/:id/match|close`, `POST /reconciliation/items/:id/resolve`, `GET /ledger/trial-balance|verify`
Governance: `GET /roles`, `POST /roles/grant`, `POST /roles/:id/revoke`, `GET /audit`, `GET /audit/verify`, `GET /metrics`, `GET|POST /support/cases…`

## Webhook contract (normalised events a provider adapter must produce)
`funding.settled`, `refund.settled`, `payout.status` (processing|paid|failed|returned, optional `settled`), `kyc.status`,
`task.completed`, `membership.payment.settled`. The sandbox signature is `x-zola-signature: t=<unix>,v1=hex(hmac_sha256(secret, t + "." + rawBody))`
with a 5-minute replay window; real adapters implement their provider's scheme in `verifyWebhook`.
