# Control traceability

Maps blueprint controls to where they are implemented and which automated test proves them.
(The `AC-nn` labels used in code comments follow the blueprint's acceptance-criteria numbering as understood when this was built —
verify the numbers against your copy of the blueprint.)

| Control | Implementation | Proof |
|---|---|---|
| Every country visible; capability only when approved | `countries`, `market_public` view, `market_capability()` | e2e *lists all countries but none available…* |
| Market activation: dual control + compliance & finance confirmations; versions immutable | `market_*` tables/triggers, `market_approve_change` (0008), `/admin/markets/*` | e2e *requires provider config, checklist…*; SQL flow test |
| Registration blocked in unapproved market | `POST /onboarding/profile` | e2e *blocks registration…* |
| KYC, age, email, holds gate money actions | `user_gate_check()` | SQL flow test; e2e eligibility |
| No task without settled funds; intent ≠ spendable | `settle_campaign_funding`, `assign_task` | e2e *advertiser → … → publish* |
| No overspend under concurrency | row lock on campaign-funds balance in `assign_task` | e2e *CONCURRENCY: 8 users race…* |
| Exactly-once reward; idempotent decide | `decide_submission`, unique `reward_awards.assignment_id` | e2e *task flow…*; SQL flow test |
| Server-side expiry releases budget; late submit refused | `expire_stale_assignments`, `submit_task` | e2e *expired assignments…* |
| Approved campaign versions immutable; reviewer ≠ creator | `campaign_versions_guard`, CHECK constraint | e2e; SQL flow test |
| Ledger append-only, balanced, no negative participant liabilities | `ledger_*` triggers, `post_journal` | SQL flow test; `/admin/ledger/verify` in e2e |
| Quote → single-use confirm; fee shown before confirm; one reservation | `create_payout_quote`, `request_payout` | e2e *payout: destination, quote…* |
| Provider timeout = unknown; no double-send; failure reverses by link | `services/payouts.ts`, `payout_fail` | e2e *provider timeout is UNKNOWN…* |
| Scoped, reason-coded, review-dated holds (no blanket lock) | `screenPayout`, `risk_holds` constraints | e2e *provider rejection… held for review* |
| Memberships cannot affect earnings; entitlements only after settlement | CHECK `membership_no_earning_features`, separate accounts | e2e *membership independence* |
| Maker-checker adjustments, reconciliation close rules, duplicate statement block | `adjustment_*`, `recon_*`, unique run hash | e2e *maker-checker adjustments…* |
| Tamper-evident admin audit + mandatory reason + same-transaction audit | `audit_write`, `audit_verify_chain`, `act()` wrapper | e2e *ledger integrity + tamper-evident audit*; SQL flow test |
| Least-privilege roles, MFA for staff, no self-grant | `requireRoles`, `user_roles` CHECK | e2e *security boundaries*, *roles grant* |
| RLS everywhere; clients cannot read ledger/KYC evidence/audit or call privileged functions | `0005_rls_grants.sql` | `supabase/tests/test_rls.sql` |
| Webhook signature, replay window, dedupe | `routes/webhooks.ts`, `providers/mock.ts` | e2e *webhook security* |
| Idempotent API mutations | `lib/http.ts idem()` | e2e (replay + key reuse → 422) |
| Data export / correction / deletion requests (FR-14) | `/me/data-requests`, `/me/data-export` | manual |

Not automatically proven (needs provider/legal/device work): real provider behaviour, statement formats, KYC evidence handling,
Flutter UI, push/email delivery, performance at scale. See `LAUNCH_CHECKLIST.md`.
