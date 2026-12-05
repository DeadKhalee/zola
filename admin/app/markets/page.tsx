import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const finish = async (message: string) => { revalidatePath('/markets'); redirect(`/markets?notice=${encodeURIComponent(message)}`); };
async function propose(fd: FormData) {
  'use server';
  const changes: Record<string, unknown> = {};
  for (const key of ['registration_enabled', 'tasks_enabled', 'reward_posting_enabled', 'membership_enabled', 'advertiser_funding_enabled', 'payout_enabled', 'fx_enabled']) changes[key] = fd.get(key) === 'on';
  const state = String(fd.get('state')); if (state) changes.state = state;
  for (const key of ['payout_currency', 'provider_config_id', 'legal_review_ref', 'approval_ticket']) { const value = String(fd.get(key) ?? '').trim(); if (value) changes[key] = value; }
  await finish(await run(() => post(`/admin/markets/${String(fd.get('code')).toUpperCase()}/changes`, { changes, reason: String(fd.get('reason')) })));
}
async function confirm(fd: FormData) {
  'use server';
  await finish(await run(() => post(`/admin/market-changes/${fd.get('id')}/confirm`, { confirm_role: fd.get('role'), evidence_ref: fd.get('evidence'), reason: String(fd.get('reason')) })));
}
async function approve(fd: FormData) {
  'use server';
  await finish(await run(() => post(`/admin/market-changes/${fd.get('id')}/approve`, { reason: String(fd.get('reason')) })));
}

export default async function Markets({ searchParams }: { searchParams: { q?: string; notice?: string } }) {
  const [markets, changes] = await Promise.all([get(`/admin/markets?q=${encodeURIComponent(searchParams.q ?? '')}`), get('/admin/market-changes?status=proposed')]);
  const active = markets.filter((market: any) => market.version);
  return (
    <Shell title="Country access">
      <Flash msg={searchParams.notice} />
      <div className="policy-note"><b>Country-by-country approval</b><span>Every country remains visible to users; transactions turn on only after legal/compliance and finance confirmations plus an independent approval.</span></div>
      <Card title="Propose a country change">
        <form action={propose as any} className="form-grid">
          <label className="form-field">Country code<input name="code" required maxLength={2} placeholder="MW" /></label>
          <label className="form-field">Market state<select name="state"><option value="">Keep current state</option><option value="not_ready">Not ready</option><option value="review">Under review</option><option value="approved">Approved</option><option value="suspended">Suspended</option><option value="retired">Retired</option></select></label>
          <div className="form-field full"><span>Capabilities to enable</span><div className="row">{['registration', 'tasks', 'reward_posting', 'membership', 'advertiser_funding', 'payout', 'fx'].map((capability) => <label key={capability}><input type="checkbox" name={`${capability}_enabled`} /> {capability.replaceAll('_', ' ')}</label>)}</div></div>
          <label className="form-field">Payout currency<input name="payout_currency" maxLength={3} placeholder="MWK" /></label>
          <label className="form-field">Provider route ID<input name="provider_config_id" /></label>
          <label className="form-field">Legal review reference<input name="legal_review_ref" /></label>
          <label className="form-field">Approval ticket<input name="approval_ticket" /></label>
          <label className="form-field full">Reason for the change<input name="reason" required minLength={3} /></label>
          <div className="form-field full"><button>Submit for approval</button></div>
        </form>
        <p className="muted small-note">Unchecked capabilities are submitted as disabled. A suspension affects new actions immediately after approval.</p>
      </Card>
      <Card title="Changes awaiting independent review">
        <Table rows={changes} cols={['id', 'country_code', 'changes', 'reason', 'proposed_by', 'confirmations']} />
        {changes.map((change: any) => <div key={change.id} className="management-row">
          <form action={confirm as any} className="row"><input type="hidden" name="id" value={change.id} /><select name="role"><option>compliance</option><option>finance</option></select><input name="evidence" placeholder="Checklist evidence reference" required /><input name="reason" placeholder="Confirmation reason" required minLength={3} /><button>Confirm checklist</button></form>
          <form action={approve as any} className="row"><input type="hidden" name="id" value={change.id} /><input name="reason" placeholder="Independent approval reason" required minLength={3} /><button>Approve change</button></form>
        </div>)}
      </Card>
      <Card title="Markets with a control record"><Table rows={active} cols={['code', 'name', 'version', 'state', 'registration_enabled', 'tasks_enabled', 'reward_posting_enabled', 'membership_enabled', 'advertiser_funding_enabled', 'payout_enabled', 'payout_currency']} /></Card>
      <Card title="All countries"><form className="row filter-form"><input name="q" placeholder="Search countries" defaultValue={searchParams.q} /><button>Search</button></form><Table rows={markets.slice(0, 60)} cols={['code', 'name', 'region', 'state']} /></Card>
    </Shell>
  );
}
