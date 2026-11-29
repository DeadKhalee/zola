# Architecture

```
Flutter app ──(Supabase Auth JWT)──▶ Express API ──▶ PostgreSQL (Supabase)  ◀── Worker (outbox, polling, housekeeping)
Next.js admin ─(server-side, aal2 token)─▶   │            ▲ ledger, RLS, SECURITY DEFINER functions
Provider webhooks (signed) ──────────────────┘            │
                              Provider adapters (payments / KYC / FX) — isolated behind api/src/providers/types.ts
```

## Trust boundaries
- **Clients** (app, browser) hold only the Supabase anon key / user JWT. RLS allows read-only access to a user's own
  safe columns (see `0005_rls_grants.sql`). Everything that moves money, changes state, or decides eligibility is a backend call.
- **API** verifies the JWT (identity only). Roles, KYC and permissions are always read from the database.
- **Database functions** (`SECURITY DEFINER`, fixed `search_path`, `EXECUTE` only for `service_role`) are the only writers of
  ledger tables, awards, audit events and balances. The API role has `SELECT` only on those tables.
- **Providers** are untrusted until a signature + timestamp are verified; webhooks are deduplicated, persisted, then processed
  asynchronously by the worker.

## Ledger accounts (per currency, per legal entity)
`CASH_CLEARING` (asset, per provider) · `CAMPAIGN_FUNDS` (liability, per campaign) · `PARTICIPANT_REWARD_PAYABLE` (liability, per user) ·
`PAYOUT_IN_FLIGHT` (liability, per user) · `PLATFORM_FEE_REVENUE` · `MEMBERSHIP_DEFERRED_REVENUE` → `MEMBERSHIP_REVENUE` ·
`TAX_PAYABLE` · `SUSPENSE` (unapplied cash) · `PROVIDER_FEE_EXPENSE` · `ADJUSTMENT_EXPENSE`

| Event | Journal |
|---|---|
| Advertiser funding settles | Dr CASH_CLEARING / Cr CAMPAIGN_FUNDS |
| Task verified (reward R + fee F) | Dr CAMPAIGN_FUNDS (R+F) / Cr PARTICIPANT_REWARD_PAYABLE R / Cr PLATFORM_FEE_REVENUE F |
| Payout confirmed | Dr REWARD_PAYABLE gross / Cr PAYOUT_IN_FLIGHT gross |
| Payout paid + settled | Dr PAYOUT_IN_FLIGHT gross / Cr CASH_CLEARING gross *(provider keeps its fee out of gross)* |
| Payout failed | linked reversal of the confirm journal |
| Payout returned after settlement | Dr CASH_CLEARING / Cr REWARD_PAYABLE |
| Membership payment | Dr CASH_CLEARING / Cr DEFERRED_REVENUE (+ TAX_PAYABLE) → daily recognition to MEMBERSHIP_REVENUE |
| Unmatched inbound cash | Dr CASH_CLEARING / Cr SUSPENSE |

A task reservation is **not** a journal: it is a row in `campaign_budget_reservations`; available budget =
`CAMPAIGN_FUNDS balance − open reservations`.

## Lifecycles (state machines)
- **Payout**: requested → screening → queued → submitted → processing → paid | failed | returned ; cancelled before provider acceptance.
  Transitions are enforced by a trigger; accepted terms (amount/fee/net/quote) are immutable.
- **Task**: assigned → submitted → settled | rejected | expired. Submission: verification_pending → verified | rejected | needs_review.
- **Campaign version**: draft → submitted → approved (immutable) | rejected; reviewer ≠ creator (DB constraint).
- **Market version**: immutable once active; changes create a new version via proposal → compliance+finance confirmation → second approver.

## Known simplifications (deliberate; see launch checklist)
- Single legal entity seeded (`ZOLA_MW`) — confirm structure with counsel before launch.
- Fixed-amount rewards only (no bounded ranges); tax on rewards not modelled (account exists).
- FX is *recorded* (provider-executed trades with evidence) but no live FX adapter exists.
- Points are stored but no points→cash conversion exists (none is permitted without disclosure).
- KYC evidence storage is metadata-only; document upload/retention jobs need your KYC provider + storage policy.
- Email/SMS/push dispatch is a stub that records in-app notifications.
