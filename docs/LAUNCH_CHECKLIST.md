# Launch checklist — what this codebase does NOT do for you

Nothing here is legal advice. Every item needs a named owner and evidence before any real money or real identity data flows.

## Must exist before a market can be switched on (the software will not enforce these facts; it only records the evidence refs)
- [ ] Legal/regulatory review for the country (payments, e-money, consumer protection, advertising, data protection) → `legal_review_ref`
- [ ] Operating entity + banking/provider contracts confirmed; settlement/safeguarding structure approved by counsel
- [ ] Licensed payment provider(s) for collections and payouts **with real adapters** (`api/src/providers/types.ts`), sandbox-tested end to end
- [ ] Licensed KYC/KYB/sanctions provider with a real adapter, documented retention and deletion schedule (`kyc_documents.retention_until`)
- [ ] FX provider/contract if cross-currency funding is offered (currently record-only)
- [ ] Finance and compliance checklists completed in *Admin → Markets* (the portal blocks activation without both confirmations)

## Security / platform
- [ ] Independent penetration test; fix findings
- [ ] Supabase production project: JWT signing keys, email verification on, MFA on, leaked-password protection, backups + PITR tested
- [ ] Secrets in a secret manager; rotate `PROVIDER_WEBHOOK_SECRET_*`; restrict network access to the DB
- [ ] Rate limiting / WAF in front of the API (only per-user task-claim limiting is built in)
- [ ] Staff device policy; hardware keys for `super_admin` and `finance_operator`
- [ ] Alerting wired to the worker's `LEDGER INVARIANT FAILURE`, webhook-failure, dead-letter and aged-payout signals (log lines + `/admin/metrics`)
- [ ] Restore drill; incident runbooks (provider outage, ledger mismatch, suspected fraud ring, data breach)

## Product / policy
- [ ] Final Terms, Privacy Notice, Rewards Terms, Advertiser Terms (versions are recorded at consent time; content is yours)
- [ ] Campaign content policy and reviewer training; appeal path for rejected tasks (support case category exists)
- [ ] Task verification rules per campaign type; fraud rules tuned with real data (`RISK_*` env, `services/payouts.ts`)
- [ ] Notification delivery (email/SMS/push) — currently only in-app records are written
- [ ] Localisation of the app and templates
- [ ] App-store review requirements, accessibility audit

## Engineering follow-ups
- [ ] Compile and test the Flutter app on devices (`flutter analyze`, `flutter test`); add integration tests
- [ ] Click-through test of the admin portal against live Supabase Auth (MFA enrolment flow, token refresh)
- [ ] Load test the task-claim and payout paths at expected peak; tune the connection pool
- [ ] Add RLS/regression tests for any new table; keep `0005_rls_grants.sql` the single source of client access
- [ ] Decide partitioning/archival for `ledger_lines`, `outbox_events`, `provider_webhook_events` at scale
