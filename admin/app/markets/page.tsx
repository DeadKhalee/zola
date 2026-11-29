import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

async function propose(fd: FormData) {
  'use server';
  const changes: Record<string, unknown> = {};
  for (const k of ['registration_enabled', 'tasks_enabled', 'reward_posting_enabled', 'membership_enabled', 'advertiser_funding_enabled', 'payout_enabled', 'fx_enabled']) changes[k] = fd.get(k) === 'on';
  const state = String(fd.get('state')); if (state) changes.state = state;
  for (const k of ['payout_currency', 'provider_config_id', 'legal_review_ref', 'approval_ticket']) { const v = String(fd.get(k) ?? '').trim(); if (v) changes[k] = v; }
  const msg = await run(() => post(`/admin/markets/${String(fd.get('code')).toUpperCase()}/changes`, { changes, reason: String(fd.get('reason')) }));
  revalidatePath('/markets'); return msg;
}
async function confirm(fd: FormData) { 'use server'; await run(() => post(`/admin/market-changes/${fd.get('id')}/confirm`, { confirm_role: fd.get('role'), evidence_ref: fd.get('evidence'), reason: 'checklist confirmed' })); revalidatePath('/markets'); }
async function approve(fd: FormData) { 'use server'; await run(() => post(`/admin/market-changes/${fd.get('id')}/approve`, { reason: String(fd.get('reason')) })); revalidatePath('/markets'); }

export default async function Markets({ searchParams }: { searchParams: { q?: string } }) {
  const [markets, changes] = await Promise.all([get(`/admin/markets?q=${encodeURIComponent(searchParams.q ?? '')}`), get('/admin/market-changes?status=proposed')]);
  const active = markets.filter((m: any) => m.version);
  return (
    <Shell title="Markets">
      <p className="muted">Every country is visible to users; a capability is live only after dual-controlled approval with legal/compliance and finance confirmation.</p>
      <Card title="Propose a change (market approver)">
        <form action={propose as any} className="row">
          <input name="code" placeholder="Country (e.g. MW)" required maxLength={2} size={6} />
          <select name="state"><option value="">(state unchanged)</option><option>not_ready</option><option>review</option><option>approved</option><option>suspended</option><option>retired</option></select>
          {['registration', 'tasks', 'reward_posting', 'membership', 'advertiser_funding', 'payout', 'fx'].map((c) => <label key={c}><input type="checkbox" name={`${c}_enabled`} /> {c}</label>)}
          <input name="payout_currency" placeholder="Currency" size={6} /><input name="provider_config_id" placeholder="Provider config id" />
          <input name="legal_review_ref" placeholder="Legal review ref" /><input name="approval_ticket" placeholder="Approval ticket" />
          <input name="reason" placeholder="Reason" required minLength={3} /><button>Propose</button>
        </form>
        <p className="muted">Unticked capabilities are set to <b>disabled</b>. Suspension takes effect immediately for new actions.</p>
      </Card>
      <Card title="Pending changes">
        <Table rows={changes} cols={['id', 'country_code', 'changes', 'reason', 'proposed_by', 'confirmations']} />
        {changes.map((c: any) => (
          <div key={c.id}>
            <form action={confirm as any} className="row"><input type="hidden" name="id" value={c.id} /><select name="role"><option>compliance</option><option>finance</option></select><input name="evidence" placeholder="Checklist evidence ref" required /><button>Confirm checklist</button></form>
            <form action={approve as any} className="row"><input type="hidden" name="id" value={c.id} /><input name="reason" placeholder="Approval reason" required minLength={3} /><button>Approve (must differ from proposer)</button></form>
          </div>
        ))}
      </Card>
      <Card title="Markets with a control record"><Table rows={active} cols={['code', 'name', 'version', 'state', 'registration_enabled', 'tasks_enabled', 'reward_posting_enabled', 'membership_enabled', 'advertiser_funding_enabled', 'payout_enabled', 'payout_currency']} /></Card>
      <Card title="All countries"><form className="row"><input name="q" placeholder="Search" defaultValue={searchParams.q} /><button>Search</button></form><Table rows={markets.slice(0, 60)} cols={['code', 'name', 'region', 'state']} /></Card>
    </Shell>
  );
}
