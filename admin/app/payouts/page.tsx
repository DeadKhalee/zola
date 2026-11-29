import { revalidatePath } from 'next/cache';
import { Card, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

const release = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/payouts/${fd.get('id')}/release-hold`, { reason: String(fd.get('reason')) })); revalidatePath('/payouts'); };
const cancel = async (fd: FormData) => { 'use server'; await run(() => post(`/admin/payouts/${fd.get('id')}/cancel`, { reason: String(fd.get('reason')) })); revalidatePath('/payouts'); };

export default async function Payouts({ searchParams }: { searchParams: { state?: string } }) {
  const state = searchParams.state ?? 'screening';
  const rows = await get(`/admin/payouts?state=${state}`);
  return (
    <Shell title="Payout operations">
      <form className="row"><select name="state" defaultValue={state}>{['screening', 'queued', 'submitted', 'processing', 'paid', 'failed', 'returned', 'cancelled'].map((s) => <option key={s}>{s}</option>)}</select><button>Filter</button></form>
      <Table rows={rows} />
      <Card title="Actions (reason required; every action is audited)">
        <form action={release as any} className="row"><input name="id" placeholder="Payout id (held)" required /><input name="reason" placeholder="Review outcome" required minLength={3} /><button>Release hold</button></form>
        <form action={cancel as any} className="row"><input name="id" placeholder="Payout id (before provider acceptance)" required /><input name="reason" placeholder="Reason" required minLength={3} /><button>Cancel &amp; restore balance</button></form>
        <p className="muted">Provider-side outcomes arrive by signed webhook or status polling. A timeout is treated as <i>unknown</i>, never as failed.</p>
      </Card>
    </Shell>
  );
}
