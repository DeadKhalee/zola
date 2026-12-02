import Link from 'next/link';
import type { ReactNode } from 'react';

const NAV = [['/', 'Overview'], ['/markets', 'Markets'], ['/kyc', 'KYC'], ['/campaigns', 'Campaigns'], ['/submissions', 'Submissions'], ['/support', 'Support'], ['/payouts', 'Payouts'], ['/reconciliation', 'Reconciliation'], ['/finance', 'Finance'], ['/risk', 'Risk'], ['/audit', 'Audit'], ['/roles', 'Roles']];

export function Shell({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="shell">
      <nav>
        <b>Zola Admin</b>
        {NAV.map(([href, label]) => <Link key={href} href={href}>{label}</Link>)}
        <form action="/login/logout" method="post"><button className="link">Sign out</button></form>
      </nav>
      <main><h1>{title}</h1>{children}</main>
    </div>
  );
}

export function Table({ rows, cols }: { rows: any[]; cols?: string[] }) {
  if (!rows?.length) return <p className="muted">Nothing here.</p>;
  const keys = cols ?? Object.keys(rows[0]);
  return (
    <div className="scroll"><table><thead><tr>{keys.map((k) => <th key={k}>{k}</th>)}</tr></thead>
      <tbody>{rows.map((r, i) => <tr key={i}>{keys.map((k) => <td key={k}>{fmt(r[k])}</td>)}</tr>)}</tbody></table></div>
  );
}
const fmt = (v: any) => v === null || v === undefined ? '' : typeof v === 'object' ? JSON.stringify(v) : String(v);

export function Flash({ msg }: { msg?: string }) {
  return msg ? <p className={msg === 'Done.' ? 'ok' : 'err'}>{msg}</p> : null;
}
export const Card = ({ title, children }: { title: string; children: ReactNode }) => <section className="card"><h3>{title}</h3>{children}</section>;
