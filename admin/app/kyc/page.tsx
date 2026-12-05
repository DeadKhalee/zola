import Link from 'next/link';
import { Card, Shell } from '@/components/ui';
import { get } from '@/lib/api';

const STATES = ['all', 'pending', 'escalated', 'more_information', 'approved', 'rejected', 'restricted'] as const;
const label = (value: string) => value.replaceAll('_', ' ');

export default async function Kyc({ searchParams }: { searchParams: { status?: string } }) {
  const status = STATES.includes(searchParams.status as any) ? searchParams.status! : 'pending';
  const rows = await get('/admin/kyc/cases' + (status === 'all' ? '' : '?status=' + encodeURIComponent(status)));
  return (
    <Shell title="Identity checks">
      <p className="page-intro">Review participant-submitted identity details. Manual form cases contain self-reported information and no document images. Case access and decisions are recorded.</p>
      <div className="filter-row" aria-label="Identity case status">{STATES.map((item) => <Link key={item} href={'/kyc?status=' + item} className={'filter-chip' + (item === status ? ' active' : '')}>{label(item)}</Link>)}</div>
      <Card title={label(status) + ' cases'}>
        {rows.length ? <div className="scroll"><table><thead><tr><th>Case</th><th>Participant</th><th>Country</th><th>Source</th><th>Status</th><th>Risk</th><th>ID type</th><th>Review target (estimate)</th><th>Opened</th><th>Reviewer</th><th></th></tr></thead>
          <tbody>{rows.map((row: any) => <tr key={row.id}>
            <td><code title={row.id}>{row.id.slice(0, 8)}…</code></td><td><code title={row.user_id}>{row.user_id.slice(0, 8)}…</code></td><td>{row.country_code}</td><td>{row.provider_code === 'manual_review' ? 'Manual form' : row.provider_code}</td>
            <td><span className={'status-tag status-' + row.status}>{label(row.status)}</span></td><td>{label(row.risk_tier ?? 'standard')}</td><td>{row.document_type ?? '—'}</td><td>{['pending', 'more_information', 'escalated'].includes(row.status) && row.next_review_at ? new Date(row.next_review_at).toLocaleTimeString() : '—'}</td>
            <td>{new Date(row.opened_at).toLocaleString()}</td><td><code title={row.reviewer_id ?? ''}>{row.reviewer_id ? row.reviewer_id.slice(0, 8) + '…' : '—'}</code></td>
            <td><Link className="text-link" href={'/kyc/' + row.id}>Review</Link></td>
          </tr>)}</tbody></table></div> : <p className="empty-state">No identity cases in this queue.</p>}
      </Card>
      <Card title="Identity data handling"><p className="muted">Manual entries are self-reported and do not include a photo of an ID. Use your approved review procedure, keep case notes free of ID numbers, and do not request identity documents in support messages.</p></Card>
    </Shell>
  );
}
