import Link from 'next/link';
import { Card, Shell, Table } from '@/components/ui';
import { get } from '@/lib/api';

function Metric({ label, value, note, href, alert = false }: { label: string; value: string | number; note: string; href?: string; alert?: boolean }) {
  const content = <><span className="metric-label">{label}</span><strong>{value}</strong><span className="metric-note">{note}</span></>;
  return href
    ? <Link className={'metric-card metric-link' + (alert ? ' metric-alert' : '')} href={href}>{content}</Link>
    : <div className={'metric-card' + (alert ? ' metric-alert' : '')}>{content}</div>;
}

export default async function Overview() {
  const m = await get('/admin/metrics');
  const openSupport = m.support_cases_by_state.reduce((sum: number, item: any) => sum + Number(item.n), 0);
  const openOutbox = m.outbox.filter((item: any) => item.state !== 'done').reduce((sum: number, item: any) => sum + Number(item.n), 0);
  return (
    <Shell title="Operations overview">
      <div className="welcome-panel">
        <div><span className="eyebrow">ZOLA · MALAWI FIRST</span><h2>Good operations start with a clear view.</h2><p>Review trust, campaign work, member payments and payout controls from one place.</p></div>
        <span className={'ledger-status ' + (m.ledger_ok ? 'ledger-good' : 'ledger-bad')}><i />{m.ledger_ok ? 'Ledger checks clear' : 'Ledger needs review'}</span>
      </div>
      <div className="grid">
        <Metric label="Task reviews" value={m.task_reviews_pending} note="Waiting for staff decision" href="/submissions?status=needs_review" alert={m.task_reviews_pending > 0} />
        <Metric label="Identity cases" value={m.identity_attention} note="Pending, information needed or escalated" href="/kyc?status=escalated" alert={m.identity_attention > 0} />
        <Metric label="Support requests" value={openSupport} note="Open, active or waiting on a reply" href="/support?state=open" alert={openSupport > 0} />
        <Metric label="Pending memberships" value={m.pending_membership_payments} note="Payment still needs provider settlement" href="/memberships?payment_state=pending" alert={m.pending_membership_payments > 0} />
        <Metric label="Active memberships" value={m.active_memberships} note="Current task-cap entitlements" href="/memberships?state=active" />
        <Metric label="Referral rewards" value={m.referral_rewards} note="Credited after first settled purchase" href="/referrals" />
        <Metric label="Verified work · 24h" value={m.verified_outcomes_24h} note="Campaign-funded rewards posted" href="/submissions?status=verified" />
        <Metric label="Oldest payout" value={m.oldest_unsettled_payout_hours + 'h'} note="Oldest unsettled request" href="/payouts?state=screening" alert={m.oldest_unsettled_payout_hours > 48} />
      </div>
      <div className="grid-two">
        <Card title="Operational health">
          <div className="health-list">
            <div><span>Ledger balance checks</span><b className={m.ledger_ok ? 'health-good' : 'health-bad'}>{m.ledger_ok ? 'Clear' : 'Investigate'}</b></div>
            <div><span>Webhook failures</span><b className={m.webhook_failures ? 'health-bad' : 'health-good'}>{m.webhook_failures}</b></div>
            <div><span>Open reconciliation exceptions</span><b className={m.open_recon_exceptions ? 'health-bad' : 'health-good'}>{m.open_recon_exceptions}</b></div>
            <div><span>Holds past review date</span><b className={m.holds_past_review ? 'health-bad' : 'health-good'}>{m.holds_past_review}</b></div>
            <div><span>Pending outbox work</span><b className={openOutbox ? 'health-bad' : 'health-good'}>{openOutbox}</b></div>
          </div>
          <div className="quick-links"><Link href="/reconciliation">Review exceptions →</Link><Link href="/audit">Open audit trail →</Link></div>
        </Card>
        <Card title="Country and identity controls">
          <p className="muted">Countries stay visible in the participant app. Registration, tasks, memberships, funding and payouts turn on only under an approved country configuration.</p>
          <div className="quick-links"><Link href="/markets">Manage country access →</Link><Link href="/kyc">Open identity queue →</Link><Link href="/risk">Review risk holds →</Link></div>
        </Card>
      </div>
      <div className="grid-two">
        <Card title="Payouts by state"><Table rows={m.payouts_by_state} /></Card>
        <Card title="Campaign budgets by currency"><Table rows={m.funded_vs_spent} /></Card>
      </div>
      <div className="grid-two">
        <Card title="Unapplied cash by currency"><Table rows={m.suspense_minor} /></Card>
        <Card title="Background work queue"><Table rows={m.outbox} /></Card>
      </div>
    </Shell>
  );
}
