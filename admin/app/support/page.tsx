import Link from 'next/link';
import { Card, Shell } from '@/components/ui';
import { get } from '@/lib/api';

const STATES = ['open', 'in_progress', 'waiting_user', 'resolved', 'closed'] as const;
type CaseState = typeof STATES[number];
const label = (value: string) => value.replaceAll('_', ' ');

export default async function SupportQueue({ searchParams }: { searchParams: { state?: string } }) {
  const state: CaseState = STATES.includes(searchParams.state as CaseState)
    ? searchParams.state as CaseState
    : 'open';
  const rows = await get('/admin/support/cases?state=' + encodeURIComponent(state));

  return (
    <Shell title="Support queue">
      <p className="page-intro">Review account requests and keep replies in the case history. Case access and staff responses are recorded in the audit log.</p>
      <div className="filter-row" aria-label="Support case state">
        {STATES.map((item) => (
          <Link key={item} href={'/support?state=' + item} className={'filter-chip' + (item === state ? ' active' : '')}>
            {label(item)}
          </Link>
        ))}
      </div>
      <Card title={label(state)}>
        {rows.length ? (
          <div className="scroll">
            <table>
              <thead><tr><th>Subject</th><th>Category</th><th>Priority</th><th>Participant</th><th>Opened</th><th>Due</th><th></th></tr></thead>
              <tbody>{rows.map((row: any) => (
                <tr key={row.id}>
                  <td><b>{row.subject}</b><div className="muted small mono">{row.id}</div></td>
                  <td>{label(row.category)}</td>
                  <td>{label(row.priority)}</td>
                  <td className="mono">{row.user_id}</td>
                  <td>{new Date(row.opened_at).toLocaleString()}</td>
                  <td>{new Date(row.due_at).toLocaleString()}</td>
                  <td><Link className="text-link" href={'/support/' + row.id}>Open</Link></td>
                </tr>
              ))}</tbody>
            </table>
          </div>
        ) : <p className="empty-state">No cases in this queue.</p>}
      </Card>
    </Shell>
  );
}
