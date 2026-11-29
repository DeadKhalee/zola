import { revalidatePath } from 'next/cache';
import { Card, Shell, Table } from '@/components/ui';
import { get, post, run } from '@/lib/api';

async function decide(fd: FormData) {
  'use server';
  await run(() => post(`/admin/kyc/cases/${fd.get('id')}/decision`, { decision: fd.get('decision'), safe_reason: String(fd.get('safe') || '') || undefined, reason: String(fd.get('reason')) }));
  revalidatePath('/kyc');
}

export default async function Kyc({ searchParams }: { searchParams: { status?: string } }) {
  const status = searchParams.status ?? 'escalated';
  const rows = await get(`/admin/kyc/cases?status=${status}`);
  return (
    <Shell title="KYC review">
      <form className="row"><select name="status" defaultValue={status}>{['escalated', 'pending', 'more_information', 'approved', 'rejected'].map((s) => <option key={s}>{s}</option>)}</select><button>Filter</button></form>
      <Table rows={rows} />
      {rows.slice(0, 20).map((r: any) => (
        <form key={r.id} action={decide as any} className="row">
          <code>{r.id.slice(0, 8)}</code><input type="hidden" name="id" value={r.id} />
          <select name="decision"><option>approved</option><option>rejected</option><option>more_information</option><option>restricted</option></select>
          <input name="safe" placeholder="User-safe reason (optional)" /><input name="reason" placeholder="Internal reason" required minLength={3} /><button>Decide</button>
        </form>
      ))}
      <Card title="Policy"><p className="muted">High-risk approvals need two distinct reviewers. Opening a case's evidence is itself audited.</p></Card>
    </Shell>
  );
}
