'use client';

import Link from 'next/link';
import { usePathname } from 'next/navigation';

const GROUPS = [
  { title: 'WORKSPACE', items: [
    { href: '/', label: 'Overview', icon: 'overview' },
    { href: '/campaigns', label: 'Campaigns', icon: 'campaigns' },
    { href: '/submissions', label: 'Task reviews', icon: 'reviews' },
    { href: '/support', label: 'Support', icon: 'support' },
  ] },
  { title: 'TRUST & SAFETY', items: [
    { href: '/kyc', label: 'Identity checks', icon: 'identity' },
    { href: '/risk', label: 'Risk controls', icon: 'risk' },
    { href: '/markets', label: 'Country access', icon: 'markets' },
  ] },
  { title: 'MONEY & MEMBERS', items: [
    { href: '/memberships', label: 'Memberships', icon: 'membership' },
    { href: '/referrals', label: 'Referrals', icon: 'referrals' },
    { href: '/payouts', label: 'Payouts', icon: 'payouts' },
    { href: '/providers', label: 'Payment partners', icon: 'markets' },
    { href: '/reconciliation', label: 'Reconciliation', icon: 'recon' },
    { href: '/finance', label: 'Ledger', icon: 'ledger' },
  ] },
  { title: 'GOVERNANCE', items: [
    { href: '/audit', label: 'Audit trail', icon: 'audit' },
    { href: '/roles', label: 'Staff access', icon: 'roles' },
  ] },
];

const ICON_PATHS: Record<string, string[]> = {
  overview: ['M3 3h8v8H3z', 'M13 3h8v5h-8z', 'M13 10h8v11h-8z', 'M3 13h8v8H3z'],
  campaigns: ['M3 11v2h4l10 5V6L7 11H3z', 'M7 13l2 6h4l-2-4', 'M20 9v6'],
  reviews: ['M9 5h11', 'M9 12h11', 'M9 19h11', 'M3 5l1.5 1.5L7 4', 'M3 12l1.5 1.5L7 11', 'M3 19l1.5 1.5L7 18'],
  support: ['M4 5h16v11H9l-5 4V5z', 'M8 9h8', 'M8 13h5'],
  identity: ['M12 22s8-4 8-11V5l-8-3-8 3v6c0 7 8 11 8 11z', 'M9 12l2 2 4-4'],
  risk: ['M12 22s8-4 8-11V5l-8-3-8 3v6c0 7 8 11 8 11z', 'M12 8v5', 'M12 17h.01'],
  markets: ['M12 22s8-4.5 8-11V5l-8-3-8 3v6c0 6.5 8 11 8 11z', 'M2 12h20', 'M12 2a15 15 0 010 20', 'M12 2a15 15 0 000 20'],
  membership: ['M12 3l2.7 5.5 6.1.9-4.4 4.3 1 6.1-5.4-2.9-5.4 2.9 1-6.1-4.4-4.3 6.1-.9L12 3z'],
  referrals: ['M16 21v-2a4 4 0 00-4-4H8a4 4 0 00-4 4v2', 'M10 11a4 4 0 100-8 4 4 0 000 8z', 'M20 8v6', 'M17 11h6'],
  payouts: ['M3 6h18v14H3z', 'M3 9h18', 'M16 15h2', 'M3 6l2-3h14l2 3'],
  recon: ['M20 7v5h-5', 'M4 17v-5h5', 'M5.5 9A7 7 0 0118 6l2 1', 'M18.5 15A7 7 0 016 18l-2-1'],
  ledger: ['M4 19V9', 'M10 19V5', 'M16 19v-7', 'M22 19V3', 'M2 21h21'],
  audit: ['M4 5h16', 'M4 12h16', 'M4 19h16', 'M2 5h.01', 'M2 12h.01', 'M2 19h.01'],
  roles: ['M16 21v-2a4 4 0 00-4-4H8a4 4 0 00-4 4v2', 'M10 11a4 4 0 100-8 4 4 0 000 8z', 'M20 8v6', 'M17 11h6'],
};

function NavIcon({ name }: { name: string }) {
  return <svg className="nav-icon" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
    {(ICON_PATHS[name] ?? ICON_PATHS.overview).map((d, index) => <path key={index} d={d} />)}
  </svg>;
}

export function AdminNav() {
  const pathname = usePathname();
  return <nav className="admin-nav" aria-label="Admin sections">
    {GROUPS.map((group) => <section className="nav-group" key={group.title}>
      <h2>{group.title}</h2>
      {group.items.map((item) => {
        const active = item.href === '/' ? pathname === '/' : pathname === item.href || pathname.startsWith(item.href + '/');
        return <Link href={item.href} key={item.href} aria-current={active ? 'page' : undefined} className={'nav-link' + (active ? ' active' : '')}>
          <NavIcon name={item.icon} /><span>{item.label}</span>
        </Link>;
      })}
    </section>)}
  </nav>;
}
