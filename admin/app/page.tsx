import { Card, Shell, Table } from '@/components/ui';
import { get } from '@/lib/api';

export default async function Overview() {
  const m = await get('/admin/metrics');
  return (
    <Shell title="Overview">
      <div className="grid">
        <Card title="Ledger invariants"><b className={m.ledger_ok ? 'ok' : 'err'}>{m.ledger_ok ? 'OK' : 'FAILURE — investigate now'}</b></Card>
        <Card title="Verified outcomes (24h)"><b>{m.verified_outcomes_24h}</b></Card>
        <Card title="Oldest unsettled payout (h)"><b>{m.oldest_unsettled_payout_hours}</b></Card>
        <Card title="Webhook failures"><b className={m.webhook_failures ? 'err' : ''}>{m.webhook_failures}</b></Card>
        <Card title="Open reconciliation exceptions"><b>{m.open_recon_exceptions}</b></Card>
        <Card title="Holds past review date"><b className={m.holds_past_review ? 'err' : ''}>{m.holds_past_review}</b></Card>
      </div>
      <Card title="Payouts by state"><Table rows={m.payouts_by_state} /></Card>
      <Card title="Campaign budget (reserved / spent)"><Table rows={m.funded_vs_spent} /></Card>
      <Card title="Unapplied cash (suspense)"><Table rows={m.suspense_minor} /></Card>
      <Card title="Outbox"><Table rows={m.outbox} /></Card>
      <Card title="KYC outcomes"><Table rows={m.kyc} /></Card>
    </Shell>
  );
}
