import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { Card, Flash, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const release = async (fd: FormData) => { 'use server'; const msg = await run(() => post(`/admin/payouts/${fd.get('id')}/release-hold`, { reason: String(fd.get('reason')) })); revalidatePath('/payouts'); redirect(`/payouts?notice=${encodeURIComponent(msg)}`); };
const cancel = async (fd: FormData) => { 'use server'; const msg = await run(() => post(`/admin/payouts/${fd.get('id')}/cancel`, { reason: String(fd.get('reason')) })); revalidatePath('/payouts'); redirect(`/payouts?notice=${encodeURIComponent(msg)}`); };

export default async function Payouts({ searchParams }: { searchParams: { state?: string; notice?: string } }) {
  const allowed = ['screening', 'queued', 'submitted', 'processing', 'paid', 'failed', 'returned', 'cancelled'];
  const state = allowed.includes(searchParams.state ?? '') ? searchParams.state! : 'screening';
  const rows = await get(`/admin/payouts?state=${encodeURIComponent(state)}`);
  return (
    <Shell title="Payout operations">
      <Flash msg={searchParams.notice} />
      <div className="policy-note"><b>Payout processing window</b><span>New payout submissions are sent to payment partners Monday to Friday, 8:00 a.m.–4:00 p.m. Malawi time (CAT, UTC+2). Requests outside that window stay queued for the next working window. Provider status updates can arrive at any time.</span></div>
      <form className="row filter-form"><label htmlFor="payout-state">Status</label><select id="payout-state" name="state" defaultValue={state}>{allowed.map((item) => <option key={item}>{item}</option>)}</select><button>Apply filter</button></form>
      <Table rows={rows} />
      <Card title="Payout actions · reason required and audited">
        <form action={release as any} className="row"><input name="id" placeholder="Held payout ID" required /><input name="reason" placeholder="Review outcome" required minLength={3} /><button>Release hold</button></form>
        <form action={cancel as any} className="row management-row"><input name="id" placeholder="Payout ID before provider acceptance" required /><input name="reason" placeholder="Cancellation reason" required minLength={3} /><button>Cancel and restore balance</button></form>
      </Card>
    </Shell>
  );
}
