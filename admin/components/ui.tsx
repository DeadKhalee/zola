import Link from 'next/link';
import type { ReactNode } from 'react';
import { AdminNav } from './admin_nav';

export function Shell({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="app-shell">
      <aside className="sidebar">
        <Link className="brand" href="/" aria-label="Zola operations overview">
          <span className="brand-mark">z</span>
          <span><b>Zola</b><small>OPERATIONS CONSOLE</small></span>
        </Link>
        <AdminNav />
        <div className="sidebar-note">
          <span className="sidebar-note-icon">✓</span>
          <div><b>Trust comes first</b><p>Rewards are funded by verified campaign work.</p></div>
        </div>
      </aside>
      <div className="workspace">
        <header className="topbar">
          <div className="topbar-heading"><span className="eyebrow">STAFF WORKSPACE</span><h1>{title}</h1></div>
          <div className="topbar-actions">
            <span className="security-label"><i /> Secure console</span>
            <form action="/login/logout" method="post"><button className="signout">Sign out</button></form>
          </div>
        </header>
        <main className="page-content">{children}</main>
        <footer className="workspace-footer"><span>Zola operations</span><span>Internal access · Actions are permission-checked and audited</span></footer>
      </div>
    </div>
  );
}

export function Table({ rows, cols }: { rows: any[]; cols?: string[] }) {
  if (!rows?.length) return <p className="muted empty-state">Nothing to show yet.</p>;
  const keys = cols ?? Object.keys(rows[0]);
  return (
    <div className="scroll"><table><thead><tr>{keys.map((key) => <th key={key}>{humanize(key)}</th>)}</tr></thead>
      <tbody>{rows.map((row, index) => <tr key={row.id ?? index}>{keys.map((key) => <td key={key}>{formatCell(key, row[key])}</td>)}</tr>)}</tbody></table></div>
  );
}

function humanize(value: string) {
  return value.replaceAll('_', ' ').replace(/\b\w/g, (letter) => letter.toUpperCase());
}

function formatCell(key: string, value: any): ReactNode {
  if (value === null || value === undefined || value === '') return <span className="muted">—</span>;
  if (typeof value === 'boolean') return <span className={'table-badge ' + (value ? 'badge-good' : 'badge-muted')}>{value ? 'Enabled' : 'Off'}</span>;
  if (typeof value === 'object') return <code className="table-json">{JSON.stringify(value)}</code>;
  if (typeof value === 'string' && /_id$/.test(key) && /^[0-9a-f-]{36}$/i.test(value)) return <code title={value}>{value.slice(0, 8)}…</code>;
  if (typeof value === 'string' && /^\d{4}-\d\d-\d\d[T ]/.test(value)) {
    const date = new Date(value);
    if (!Number.isNaN(date.getTime())) return <time dateTime={value}>{date.toLocaleString()}</time>;
  }
  return String(value);
}

export function Flash({ msg }: { msg?: string }) {
  return msg ? <p className={msg === 'Done.' ? 'flash flash-ok' : 'flash flash-error'} role="status">{msg}</p> : null;
}
export const Card = ({ title, children }: { title: string; children: ReactNode }) => <section className="card"><div className="card-heading"><h2>{title}</h2></div>{children}</section>;
