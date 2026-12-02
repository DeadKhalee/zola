import Link from 'next/link';
import { Card, Shell } from '@/components/ui';
import { get } from '@/lib/api';

const STATUSES = ['needs_review', 'verification_pending', 'submitted', 'verified', 'rejected'] as const;
type SubmissionStatus = typeof STATUSES[number];
const statusLabel: Record<SubmissionStatus, string> = {
  needs_review: 'Needs review',
  verification_pending: 'Verification pending',
  submitted: 'Submitted',
  verified: 'Verified',
  rejected: 'Rejected',
};

function formatMoney(minor: string | number, currency: string, exponent: number) {
  const amount = BigInt(minor);
  const scale = 10n ** BigInt(exponent);
  const whole = (amount / scale).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  const fraction = exponent ? '.' + (amount % scale).toString().padStart(exponent, '0') : '';
  return currency + ' ' + whole + fraction;
}

export default async function Submissions({ searchParams }: { searchParams: { status?: string } }) {
  const status: SubmissionStatus = STATUSES.includes(searchParams.status as SubmissionStatus)
    ? searchParams.status as SubmissionStatus
    : 'needs_review';
  const rows = await get('/admin/submissions?status=' + encodeURIComponent(status));

  return (
    <Shell title="Task submissions">
      <p className="page-intro">Review task evidence against the campaign instructions. Verified work is rewarded from the campaign’s funded budget.</p>
      <div className="filter-row" aria-label="Submission status">
        {STATUSES.map((item) => (
          <Link key={item} href={'/submissions?status=' + item} className={'filter-chip' + (item === status ? ' active' : '')}>
            {statusLabel[item]}
          </Link>
        ))}
      </div>
      <Card title={statusLabel[status]}>
        {rows.length ? (
          <div className="scroll">
            <table>
              <thead><tr><th>Task</th><th>Advertiser</th><th>Country</th><th>Reward</th><th>Submitted</th><th>Status</th><th></th></tr></thead>
              <tbody>
                {rows.map((row: any) => (
                  <tr key={row.id}>
                    <td><b>{row.title}</b><div className="muted small">{row.task_type.replaceAll('_', ' ')}</div></td>
                    <td>{row.advertiser}</td>
                    <td>{row.country_code}</td>
                    <td>{formatMoney(row.reward_amount_minor, row.reward_currency, row.reward_currency_exponent)}</td>
                    <td>{new Date(row.submitted_at).toLocaleString()}</td>
                    <td><span className={'status-tag status-' + row.status}>{statusLabel[row.status as SubmissionStatus] ?? row.status}</span></td>
                    <td><Link className="text-link" href={'/submissions/' + row.id}>Review</Link></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : <p className="empty-state">No submissions in this queue.</p>}
      </Card>
    </Shell>
  );
}